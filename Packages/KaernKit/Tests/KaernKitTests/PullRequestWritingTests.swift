import Foundation
import Testing
@testable import KaernKit

/// What was sent to the stand-in, in order: the name of each request and what came with it.
private final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [(name: String, variables: [String: Any])] = []

    func add(_ name: String, _ variables: [String: Any]) { lock.withLock { all.append((name, variables)) } }
    var names: [String] { lock.withLock { all.map(\.name) } }
    /// The `input` of the one change, as text to compare ("body=Hi subjectId=PR_1").
    func input(_ at: Int = 0) -> String { lock.withLock { Self.text(all[at].variables["input"] as? [String: Any] ?? all[at].variables) } }

    static func text(_ input: [String: Any]) -> String {
        input.sorted { $0.key < $1.key }.map { key, value in
            let shown = (value as? [String: Any]).map { "{\(text($0))}" } ?? (value as? [[String: Any]]).map { "[" + $0.map { "{\(text($0))}" }.joined(separator: ", ") + "]" }
                ?? (value as? [String])?.joined(separator: ",") ?? "\(value)"
            return "\(key)=\(shown)"
        }.joined(separator: " ")
    }
}

@Suite("Writing on a pull request", .hangGuard)
struct PullRequestWritingTests {
    private static func pending(body: String = "", comments: [String] = [], head: String = "abc", id: String = "PRR_9") -> String {
        #"{"id": "\#(id)", "body": "\#(body)", "state": "PENDING", "pullRequest": {"id": "PR_15", "headRefOid": "\#(head)"}, "comments": \#(Piece.page(comments))}"#
    }

    /// A client whose every change gets `answer` for its payload.
    private static func answering(_ answer: @escaping @Sendable (String) -> String) -> (GitHubStandIn, GitHubClient, Sent) {
        let sent = Sent()
        let github = GitHubStandIn { name, variables in
            sent.add(name, variables)
            if name == "VerifyPendingReview" { return .init(body: #"{"data":{"node":\#(answer(name))}}"#) }
            return .init(body: #"{"data": {"done": \#(answer(name))}}"#)
        }
        return (github, github.client(), sent)
    }

    @Test func sendsAComment() async throws {
        let (github, client, sent) = Self.answering { _ in #"{"commentEdge": {"node": {\#(Piece.text("IC_9", by: "progresshans", "Hi"))}}}"# }
        let event = try await client.addComment("Hi", to: "PR_15")
        #expect(sent.names == ["AddComment"] && sent.input() == "body=Hi subjectId=PR_15")
        guard case .comment(let comment) = event.kind else { Issue.record("not a comment"); return }
        #expect(event.id == "IC_9" && comment.markdown == "Hi" && comment.html == "<p>Hi</p>")
        withExtendedLifetime(github) {}
    }

    @Test func answersInAConversation() async throws {
        let (github, client, sent) = Self.answering { _ in #"{"comment": {"state": "PENDING", \#(Piece.text("PRRC_9", "Sure"))}}"# }
        let comment = try await client.reply("Sure", in: "PRRT_1", review: "PRR_mine")
        #expect(sent.input() == "body=Sure pullRequestReviewId=PRR_mine pullRequestReviewThreadId=PRRT_1")
        #expect(comment.isPending)
        withExtendedLifetime(github) {}
    }

    @Test func resolvesAndOpensAgain() async throws {
        let (github, client, sent) = Self.answering { name in #"{"thread": \#(Piece.thread("PRRT_1", review: "PRR_1", resolvedBy: name == "ResolveReviewThread" ? "progresshans" : nil))}"# }
        #expect(try await client.setResolved(true, thread: "PRRT_1").resolvedBy?.login == "progresshans")
        #expect(try await client.setResolved(false, thread: "PRRT_1").isResolved == false)
        #expect(sent.names == ["ResolveReviewThread", "UnresolveReviewThread"])
        withExtendedLifetime(github) {}
    }

    @Test func changesTextsWhereTheyAre() async throws {
        let (github, client, sent) = Self.answering { _ in #"{"text": {\#(Piece.text("X_1", "New"))}}"# }
        for place in [HostingCommentPlace.description, .conversation, .review, .thread] {
            #expect(try await client.edit(place, "X_1", to: "New").markdown == "New")
        }
        try await client.delete(.conversation, "X_1")
        try await client.delete(.thread, "X_1")
        #expect(sent.names == ["UpdatePullRequest", "UpdateIssueComment", "UpdatePullRequestReview", "UpdatePullRequestReviewComment", "DeleteIssueComment", "DeletePullRequestReviewComment"])
        #expect((0 ..< 4).map(sent.input) == ["body=New pullRequestId=X_1", "body=New id=X_1", "body=New pullRequestReviewId=X_1", "body=New pullRequestReviewCommentId=X_1"])
        withExtendedLifetime(github) {}
    }

    @Test func reacts() async throws {
        let (github, client, sent) = Self.answering { _ in
            #"{"subject": {"reactionGroups": [{"content": "ROCKET", "viewerHasReacted": true, "reactors": {"totalCount": 1, "nodes": [{"login": "progresshans"}]}}]}}"#
        }
        let reactions = try await client.react(.rocket, on: true, to: "IC_1")
        #expect(reactions == [HostingReaction(kind: .rocket, count: 1, isYours: true, people: [HostingPerson(login: "progresshans")])])
        _ = try await client.react(.rocket, on: false, to: "IC_1")
        #expect(sent.names == ["AddReaction", "RemoveReaction"] && sent.input() == "content=ROCKET subjectId=IC_1")
        withExtendedLifetime(github) {}
    }

    @Test func beginsAConversationOnLines() async throws {
        let (github, client, sent) = Self.answering { _ in #"{"pullRequestReview": {"id": "PRR_9"}}"# }
        try await client.beginThread(NewReviewThread(path: "A.swift", line: 31, text: "One"), on: "PR_15", commit: "abc", isPending: false)
        try await client.beginThread(NewReviewThread(path: "A.swift", line: 31, firstLine: 27, side: .old, text: "Two"), on: "PR_15", commit: "abc", isPending: true)
        // In one request, about the commit it was written on: sent right away, or as the beginning of a review.
        #expect(sent.names == ["AddPullRequestReview", "AddPullRequestReview"])
        #expect(sent.input(0) == "commitOID=abc event=COMMENT pullRequestId=PR_15 threads=[{body=One line=31 path=A.swift side=RIGHT}]")
        #expect(sent.input(1) == "commitOID=abc pullRequestId=PR_15 threads=[{body=Two line=31 path=A.swift side=LEFT startLine=27 startSide=LEFT}]")
        withExtendedLifetime(github) {}
    }

    @Test func beginsAConversationOnAFile() async throws {
        let (github, client, sent) = Self.answering { name in
            if name == "VerifyPendingReview" { return Self.pending(comments: [#"{"id":"PRRT_9-0","body":"All of it"}"#]) }
            return name == "AddPullRequestReviewThread" ? #"{"thread": \#(Piece.thread("PRRT_9", review: "PRR_9", subject: "FILE"))}"#
                : #"{"pullRequestReview": {"id": "PRR_9", "state": "COMMENTED", \#(Piece.text("PRR_9", ""))}}"#
        }
        try await client.beginThread(NewReviewThread(path: "A.swift", line: nil, text: "All of it"), on: "PR_15", commit: "abc", isPending: false)
        #expect(sent.names == ["AddPullRequestReview", "AddPullRequestReviewThread", "VerifyPendingReview", "SubmitPullRequestReview"])
        #expect(sent.input(1) == "body=All of it path=A.swift pullRequestReviewId=PRR_9 subjectType=FILE")
        try await client.beginThread(NewReviewThread(path: "A.swift", line: nil, text: "All of it"), on: "PR_15", commit: "abc", isPending: true)
        #expect(sent.names.count == 6, "a review that only begins isn't submitted")
        withExtendedLifetime(github) {}
    }

    @Test func saysWhenACommentWentNowhere() async throws {
        let (github, client, _) = Self.answering { _ in #"{"thread": null}"# }
        await #expect(throws: HostingProblem.failed("GitHub didn’t take it. Its lines may not be in the changes anymore.")) {
            try await client.addThread(NewReviewThread(path: "A.swift", line: 900, text: "x"), to: "PRR_9")
        }
        withExtendedLifetime(github) {}
    }

    @Test func asksForTheCommitsThereAreNow() async throws {
        let github = GitHubStandIn { name, variables in
            #expect(name == "PullRequestCommits" && variables["number"] as? Int == 15)
            return .init(body: #"{"data": {"repository": {"pullRequest": {"baseRefOid": "b0", "headRefOid": "c2"}}}}"#)
        }
        // (Where a pull request begins is only in the REST API.)
        let compared = GitHubStandIn { name, _ in
            name == "GET repos/progresshans/powerlens/compare/b0...c2" ? .init(body: #"{"status": "diverged", "merge_base_commit": {"sha": "a1", "commit": {}}, "commits": []}"#)
                : .init(status: 404, body: #"{"message": "No common ancestor between b0 and c3."}"#)
        }
        #expect(try await compared.client().mergeBase(of: "progresshans/powerlens", "b0", "c2") == "a1")
        await #expect(throws: HostingProblem.notFound) { try await compared.client().mergeBase(of: "progresshans/powerlens", "b0", "c3") }
        let now = try await github.client().pullRequestCommits(of: "progresshans/powerlens", number: 15)
        #expect(now == (base: "b0", head: "c2"))
        let none = GitHubStandIn { _, _ in .init(body: #"{"data": {"repository": {"pullRequest": null}}, "errors": [{"type": "NOT_FOUND", "message": "No"}]}"#) }
        await #expect(throws: HostingProblem.notFound) { try await none.client().pullRequestCommits(of: "progresshans/powerlens", number: 15) }
    }

    @Test func leavesNoReviewBehindWhenItFails() async throws {
        let sent = Sent()
        let github = GitHubStandIn { name, variables in
            sent.add(name, variables)
            if name == "VerifyPendingReview" { return .init(body: #"{"data":{"node":\#(Self.pending())}}"#) }
            return name == "AddPullRequestReviewThread"
                ? .init(body: #"{"data": {"done": null}, "errors": [{"type": "UNPROCESSABLE", "message": "Path is not part of the diff"}]}"#)
                : .init(body: #"{"data": {"done": {"pullRequestReview": {"id": "PRR_9"}}}}"#)
        }
        await #expect(throws: HostingProblem.failed("Path is not part of the diff")) {
            try await github.client().beginThread(NewReviewThread(path: "A.swift", line: nil, text: "x"), on: "PR_15", commit: "abc", isPending: false)
        }
        #expect(sent.names == ["AddPullRequestReview", "AddPullRequestReviewThread", "VerifyPendingReview", "DeletePullRequestReview"])
    }

    @Test func submitsAReview() async throws {
        let (github, client, sent) = Self.answering { name in
            name == "VerifyPendingReview" ? Self.pending()
                : #"{"pullRequestReview": {"state": "APPROVED", "submittedAt": "2026-09-29T09:00:00Z", \#(Piece.text("PRR_9", by: "progresshans", "Good"))}}"#
        }
        func snapshot(_ review: PullRequestDetails.PendingReview?) -> PullRequestDetails.ReviewSnapshot {
            .init(pullRequest: "PR_15", head: "abc", pending: review, comments: [:])
        }
        let begun = try await client.submitReview(snapshot(.init(id: "PRR_9")), .approve, text: "Good")
        #expect(begun.date == ISO8601DateFormatter().date(from: "2026-09-29T09:00:00Z"))
        guard case .review(_, .approved) = begun.kind else { Issue.record("not an approval"); return }
        _ = try await client.submitReview(snapshot(nil), .requestChanges, text: "")
        #expect(sent.names == ["VerifyPendingReview", "SubmitPullRequestReview", "AddPullRequestReview"])
        #expect(sent.input(1) == "body=Good event=APPROVE pullRequestReviewId=PRR_9")
        #expect(sent.input(2) == "commitOID=abc event=REQUEST_CHANGES pullRequestId=PR_15")
        // Without words: GitHub is told so only when the review has some there that were taken out.
        _ = try await client.submitReview(snapshot(.init(id: "PRR_9")), .approve, text: "")
        #expect(sent.input(4) == "event=APPROVE pullRequestReviewId=PRR_9")
        let (other, editing, cleared) = Self.answering { name in
            name == "VerifyPendingReview" ? Self.pending(body: "So far")
                : #"{"pullRequestReview": {"state": "APPROVED", \#(Piece.text("PRR_9", ""))}}"#
        }
        _ = try await editing.submitReview(snapshot(.init(id: "PRR_9", text: "So far")), .approve, text: "")
        #expect(cleared.input(1) == "body= event=APPROVE pullRequestReviewId=PRR_9")
        withExtendedLifetime((github, other)) {}
    }

    @Test func verifiesEveryCommentAndTheReviewItselfBeforeEitherMutation() async throws {
        let first = #"{"id":"C1","body":"One"}"#, second = #"{"id":"C2","body":"Two"}"#
        let expected = PullRequestDetails.ReviewSnapshot(pullRequest: "PR_15", head: "abc", pending: .init(id: "PRR_9"),
                                                        comments: ["C1": "One", "C2": "Two"])
        let same = Self.pending(comments: [second, first])
        for different in [Self.pending(comments: [first, first]), Self.pending(comments: [second]), same.replacing("Two", with: "Edited"),
                          same.replacing("abc", with: "def"), same.replacing("PR_15", with: "PR_16"), same.replacing("PRR_9", with: "PRR_new"),
                          same.replacing("PENDING", with: "COMMENTED"), Self.pending(body: "Changed", comments: [first, second]), "null"] {
            let (github, client, sent) = Self.answering { _ in different }
            let changed = ReviewCheckFailure(problem: .failed("The review changed on GitHub. Check its comments again"))
            await #expect(throws: changed) { try await client.discardReview(expected) }
            await #expect(throws: changed) { try await client.submitReview(expected, .approve, text: "Good") }
            #expect(sent.names == ["VerifyPendingReview", "VerifyPendingReview"])
            withExtendedLifetime(github) {}
        }
        // Reordering is harmless.
        let (github, client, sent) = Self.answering { name in name == "VerifyPendingReview" ? same : #"{"clientMutationId":null}"# }
        try await client.discardReview(expected)
        #expect(sent.names == ["VerifyPendingReview", "DeletePullRequestReview"])
        #expect(sent.input(0) == "review=PRR_9" && sent.input(1) == "pullRequestReviewId=PRR_9")
        withExtendedLifetime(github) {}
    }

    @Test func aPartialVerificationIsNeverADiscard() async throws {
        let expected = PullRequestDetails.ReviewSnapshot(pullRequest: "PR_15", head: "abc", pending: .init(id: "PRR_9"), comments: [:])
        let sent = Sent()
        let github = GitHubStandIn { name, variables in
            sent.add(name, variables)
            return .init(body: #"{"data":{"node":\#(Self.pending())},"errors":[{"message":"Incomplete","path":["node","comments"]}]}"#)
        }
        await #expect(throws: ReviewCheckFailure(problem: .failed("Incomplete"))) { try await github.client().discardReview(expected) }
        #expect(sent.names == ["VerifyPendingReview"])
    }

    @Test func aTemporaryFileReviewNeverSubmitsOrDiscardsUnexpectedComments() async throws {
        let (github, client, sent) = Self.answering { name in
            switch name {
            case "VerifyPendingReview": Self.pending(comments: [#"{"id":"web","body":"Someone else"}"#])
            case "AddPullRequestReviewThread": #"{"thread": \#(Piece.thread("PRRT_9", review: "PRR_9", subject: "FILE"))}"#
            default: #"{"pullRequestReview": {"id": "PRR_9"}}"#
            }
        }
        await #expect(throws: ReviewCheckFailure.self) {
            try await client.beginThread(.init(path: "A.swift", line: nil, text: "My note"), on: "PR_15", commit: "abc", isPending: false)
        }
        #expect(sent.names == ["AddPullRequestReview", "AddPullRequestReviewThread", "VerifyPendingReview"])
        withExtendedLifetime(github) {}
    }

    @Test func marksManyFilesInFewRequests() async throws {
        let sent = Sent()
        let github = GitHubStandIn { name, variables in
            sent.add(name, variables)
            return .init(body: #"{"data": {}}"#)
        }
        let all = try await github.client().setViewed(true, (0 ..< 60).map { "F\($0).swift" }, in: "PR_15")
        #expect(all.done.count == 60 && all.problem == nil)
        #expect(sent.names == ["MarkFilesAsViewed", "MarkFilesAsViewed", "MarkFilesAsViewed"])
        #expect(sent.input(2).split(separator: "} ").count == 10)
        _ = try await github.client().setViewed(false, ["A.swift"], in: "PR_15")
        #expect(sent.names.last == "UnmarkFilesAsViewed" && sent.input(3) == "i0={path=A.swift pullRequestId=PR_15}")
    }

    /// Of many files GitHub may mark some, and then turn one down or be gone: the ones it did are known.
    @Test func saysWhichFilesWereMarked() async throws {
        let paths = (0 ..< 30).map { "F\($0).swift" }
        let sent = Sent()
        let gone = GitHubStandIn { name, variables in
            sent.add(name, variables)
            return sent.names.count == 1 ? .init(body: #"{"data": {}}"#) : .init(status: 502, body: "<html>")
        }
        let half = try await gone.client().setViewed(true, paths, in: "PR_15")
        #expect(half.done == Array(paths.prefix(25)) && half.problem != nil)
        let picky = GitHubStandIn { _, _ in
            .init(body: #"{"data": {"f0": {"clientMutationId": null}, "f1": null, "f2": {"clientMutationId": null}}, "errors": [{"type": "NOT_FOUND", "path": ["f1"], "message": "Could not resolve to a file"}]}"#)
        }
        let some = try await picky.client().setViewed(true, Array(paths.prefix(3)), in: "PR_15")
        #expect(some.done == ["F0.swift", "F2.swift"] && some.problem == .notFound)
    }

    @Test func asksPeopleAndRunsChecksAgain() async throws {
        let sent = Sent()
        let github = GitHubStandIn { name, variables in
            sent.add(name, variables)
            return .init(status: 201, body: name == "ReviewersToAsk" ? #"{"data": {"repository": {"assignableUsers": {"nodes": [{"login": "yuna-seo", "name": "Yuna Seo"}, null]}}}}"# : "{}")
        }
        let client = github.client()
        try await client.askForReview(["minji-park"], number: 15, in: "progresshans/powerlens")
        try await client.takeBackRequest(to: "minji-park", number: 15, in: "progresshans/powerlens")
        try await client.rerunFailedJobs(run: 77, in: "progresshans/powerlens")
        #expect(try await client.reviewers(in: "progresshans/powerlens", matching: "yu") == [HostingPerson(login: "yuna-seo", name: "Yuna Seo")])
        #expect(sent.names == ["POST repos/progresshans/powerlens/pulls/15/requested_reviewers", "DELETE repos/progresshans/powerlens/pulls/15/requested_reviewers",
                               "POST repos/progresshans/powerlens/actions/runs/77/rerun-failed-jobs", "ReviewersToAsk"])
        #expect(sent.input(0) == "reviewers=minji-park")
    }

    @Test func saysWhyGitHubTurnedAChangeDown() async throws {
        func problem(_ answer: GitHubStandIn.Answer, _ change: (GitHubClient) async throws -> Void) async -> HostingProblem? {
            let github = GitHubStandIn { _, _ in answer }
            do { try await change(github.client()) } catch { return error as? HostingProblem }
            return nil
        }
        #expect(await problem(.init(body: #"{"data": {"done": null}, "errors": [{"type": "FORBIDDEN", "message": "Resource not accessible by personal access token"}]}"#)) {
            _ = try await $0.addComment("Hi", to: "PR_15")
        } == .noPermission(fineGrained: false))
        #expect(await problem(.init(status: 403, body: #"{"message": "Resource not accessible by personal access token"}"#)) {
            try await $0.rerunFailedJobs(run: 1, in: "a/b")
        } == .noPermission(fineGrained: false))
        // Not everything it turns down is a matter of permission.
        #expect(await problem(.init(status: 403, body: #"{"message": "This workflow is already running"}"#)) {
            try await $0.rerunFailedJobs(run: 1, in: "a/b")
        } == .failed("This workflow is already running"))
        #expect(await problem(.init(status: 403, body: #"{"message": "Must have admin rights to Repository."}"#)) {
            try await $0.rerunFailedJobs(run: 1, in: "a/b")
        } == .noPermission(fineGrained: false))
        #expect(await problem(.init(status: 422, body: #"{"message": "Review cannot be requested from pull request author."}"#)) {
            try await $0.askForReview(["a"], number: 1, in: "a/b")
        } == .failed("Review cannot be requested from pull request author."))
    }

    /// Its own answer doesn't say that a team that's asked is one of yours: the list's row does.
    @Test func keepsThatYourTeamIsAsked() {
        func pull(_ review: ReviewSummary, team: Bool = true, _ state: PullRequest.State = .open) -> PullRequest {
            PullRequest(number: 15, title: "One", page: URL(string: "https://github.com")!, state: state, isDraft: false, created: .distantPast, updated: .distantPast,
                        author: HostingPerson(login: "sungho-lee"), isYours: false, isFromFork: false, headBranch: "x", headCommit: "c1", baseBranch: "develop",
                        checks: nil, reviewers: [], review: review, asksTeam: team)
        }
        #expect(pull(.approved).knowing(pull(.waitingOnYou)).review == .waitingOnYou)
        #expect(pull(.waitingForReview).knowing(pull(.waitingForReview)).review == .waitingForReview, "not one of yours")
        #expect(pull(.approved, team: false).knowing(pull(.waitingOnYou)).review == .approved, "the team isn't asked anymore")
        #expect(pull(.approved).knowing(pull(.waitingOnYou, team: false)).review == .approved, "you were asked by name, and aren't anymore")
        #expect(pull(.approved, .merged).knowing(pull(.waitingOnYou)).review == .approved)
        #expect(pull(.approved).knowing(nil).review == .approved)
    }

    // MARK: Showing it at once

    private static let you = HostingPerson(login: "progresshans"), minji = HostingPerson(login: "minji-park")

    private static func details(reviewers: [PullRequest.Reviewer] = [], review: ReviewSummary = .noReviews, yours: Bool = false) -> PullRequestDetails {
        func text(_ id: String, _ person: HostingPerson, pending: Bool = false) -> HostingComment {
            HostingComment(id: id, author: person, isYours: person == you, created: .distantPast, markdown: id, html: id, isPending: pending)
        }
        let pull = PullRequest(number: 15, title: "One", page: URL(string: "https://github.com")!, state: .open, isDraft: false, created: .distantPast, updated: .distantPast,
                               author: yours ? you : minji, isYours: yours, isFromFork: false, headBranch: "a", headCommit: "b", baseBranch: "c", reviewers: reviewers, review: review, asksTeam: false)
        return PullRequestDetails(
            pull: pull, repository: "progresshans/powerlens", viewer: you, description: text("PR", minji), baseCommit: "d",
            files: [.init(path: "A.swift", additions: 1, deletions: 0), .init(path: "B.swift", additions: 1, deletions: 0)], pendingReview: .init(id: "PRR_mine"),
            timeline: [TimelineEvent(id: "IC_1", date: .distantPast, actor: minji, kind: .comment(text("IC_1", minji))),
                       TimelineEvent(id: "PRR_1", date: .distantPast, actor: minji, kind: .review(text("PRR_1", minji), .commented))],
            threads: [ReviewThread(id: "T1", path: "A.swift", line: 1, canResolve: true, review: "PRR_1", comments: [text("C1", minji), text("C2", you)]),
                      ReviewThread(id: "T2", path: "B.swift", line: 2, review: "PRR_mine", comments: [text("C3", you, pending: true)])])
    }

    @Test func changesWhatIsThere() {
        var details = Self.details()
        for id in ["PR", "IC_1", "PRR_1", "C2"] { details.update(id) { $0.markdown = "new \(id)" } }
        #expect(details.comments.map(\.markdown) == ["new PR", "new IC_1", "new PRR_1", "C1", "new C2", "C3"])
        details.setResolved(true, thread: "T1")
        #expect(details.threads[0].isResolved && details.threads[0].resolvedBy == Self.you && details.threads[0].canReopen && !details.threads[0].canResolve)
        details.add(HostingComment(id: "C4", author: Self.you, created: .now, markdown: "", html: ""), to: "T1")
        #expect(details.threads[0].commentCount == 3 && details.threads[0].comments.last?.id == "C4")
        // A conversation goes with its last comment, a comment by itself from the timeline.
        details.remove("C3")
        details.remove("IC_1")
        #expect(details.threads.map(\.id) == ["T1"] && details.timeline.map(\.id) == ["PRR_1"])
        details.setViewed(true, ["B.swift"])
        #expect(details.files.map(\.viewed) == [.no, .yes])
    }

    @Test func resolutionOwnsNeitherCommentsNorTheLifetimeOfAThread() {
        var details = Self.details()
        let original = details.threads[0].resolution
        details.setResolved(true, thread: "T1")
        let resolved = details.threads[0].resolution
        details.update("C1") { $0.reactions = [.init(kind: .heart, count: 1, isYours: true, people: [Self.you])] }
        details.add(HostingComment(id: "reply", author: Self.you, created: .now, markdown: "Here", html: "Here"), to: "T1")
        let current = details.threads[0].comments
        for resolution in [original, resolved] {
            details.setResolution(resolution, thread: "T1")
            #expect(details.threads[0].comments == current && details.threads[0].resolution == resolution)
        }
        for comment in current { details.remove(comment.id) }
        details.setResolution(resolved, thread: "T1")
        #expect(!details.threads.contains { $0.id == "T1" })
    }

    @Test func anAmbiguousOrIncompleteReviewHasNoSnapshot() throws {
        var details = Self.details()
        let complete = try #require(details.reviewSnapshot)
        #expect(complete.comments == ["C3": "C3"])
        details.threads[1].commentCount += 1
        #expect(!details.isReviewComplete && details.reviewSnapshot == nil)
        details.threads[1].comments.append(details.threads[1].comments[0])
        #expect(details.reviewSnapshot == nil)
        details.pendingReview = nil
        #expect(!details.isReviewComplete && details.reviewSnapshot == nil)
    }

    @Test func aReviewThatWentOut() {
        func after(_ decision: ReviewDecision, _ reviewers: [PullRequest.Reviewer], _ review: ReviewSummary, yours: Bool = false) -> PullRequestDetails {
            var details = Self.details(reviewers: reviewers, review: review, yours: yours)
            let words = HostingComment(id: "PRR_mine", author: Self.you, created: .now, markdown: "", html: "")
            details.submitted(TimelineEvent(id: "PRR_mine", date: .now, actor: Self.you, kind: .review(words, .commented)), decision)
            return details
        }
        let asked = [PullRequest.Reviewer(person: Self.you, verdict: .requested)]
        let approved = after(.approve, asked, .waitingOnYou)
        #expect(approved.pendingReview == nil && approved.pendingThreads.isEmpty && approved.sharedThreads.count == 2)
        #expect(approved.conversation.last?.threads.map(\.id) == ["T2"], "its comments are under it")
        #expect(approved.pull.review == .approved && approved.pull.reviewers.map(\.verdict) == [.approved])
        #expect(after(.requestChanges, asked, .waitingOnYou).pull.review == .changesRequested)
        #expect(after(.comment, asked, .waitingOnYou).pull.review == .commented)
        // Words after an approval leave the approval.
        #expect(after(.comment, [.init(person: Self.you, verdict: .approved)], .approved).pull.reviewers.map(\.verdict) == [.approved])
        #expect(after(.comment, [], .noReviews, yours: true).pull.reviewers.isEmpty, "you don't review your own")
    }

    @Test func askingSomeone() {
        var details = Self.details(reviewers: [.init(person: Self.minji, verdict: .approved)], review: .approved)
        details.asked(Self.minji)
        #expect(details.pull.reviewers == [.init(person: Self.minji, verdict: .requested)])
        details.tookBackRequest(to: Self.minji)
        #expect(details.pull.reviewers.isEmpty)
    }

    /// Two at once, and neither gets through: nobody is left who wasn't asked before.
    @Test func askingSomeoneInVain() {
        let sungho = HostingPerson(login: "sungho-lee"), before = Self.details(reviewers: [.init(person: Self.minji, verdict: .commented)], review: .commented)
        var details = before
        details.asked(Self.minji)
        let between = details
        details.asked(sungho)
        #expect(details.pull.review == .waitingForReview && details.pull.reviewers.map(\.person) == [sungho, Self.minji])
        details.putBack(Self.minji, from: before)
        #expect(details.pull.reviewers == [.init(person: Self.minji, verdict: .commented), .init(person: sungho, verdict: .requested)])
        #expect(details.pull.review == .waitingForReview, "the other one is still asked")
        details.putBack(sungho, from: between)
        #expect(details.pull == before.pull)

        // A request that couldn't be taken back stands again, and so does the wait for it.
        let asked = Self.details(reviewers: [.init(person: Self.minji, verdict: .requested)], review: .waitingForReview)
        details = asked
        details.tookBackRequest(to: Self.minji)
        #expect(details.pull.review == .noReviews)
        details.putBack(Self.minji, from: asked)
        #expect(details.pull == asked.pull)

        // The branch's rules want a review, whoever is asked.
        let ruled = Self.details(review: .waitingForReview)
        details = ruled
        details.asked(sungho)
        details.putBack(sungho, from: ruled)
        #expect(details.pull == ruled.pull)
    }
}
