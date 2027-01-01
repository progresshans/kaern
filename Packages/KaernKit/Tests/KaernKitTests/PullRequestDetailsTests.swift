import Foundation
import Testing
@testable import KaernKit

/// Pieces of a pull request's page as GitHub's answers have them.
enum Piece {
    static func person(_ login: String?) -> String { login.map { #"{"login": "\#($0)", "name": \#($0 == "minji-park" ? "\"Minji Park\"" : "null")}"# } ?? "null" }

    static func text(_ id: String, by author: String? = "minji-park", _ words: String = "Looks right.", at time: String = "2026-09-29T07:00:00Z", more: String = "") -> String {
        #""id": "\#(id)", "url": "https://github.com/progresshans/powerlens/pull/15#\#(id)", "createdAt": "\#(time)", "lastEditedAt": null, "body": "\#(words)", "#
            + #""bodyHTML": "\#(words.isEmpty ? "" : "<p>\(words)</p>")", "viewerDidAuthor": false, "viewerCanUpdate": false, "viewerCanDelete": false, "#
            + #""isMinimized": false, "minimizedReason": null, "author": \#(person(author)), "reactionGroups": []\#(more)"#
    }

    static func event(_ kind: String, _ id: String, _ more: String, by actor: String = "sungho-lee", at time: String = "2026-09-29T07:00:00Z") -> String {
        #"{"__typename": "\#(kind)", "id": "\#(id)", "createdAt": "\#(time)", "actor": \#(person(actor))\#(more.isEmpty ? "" : ", " + more)}"#
    }

    static func commit(_ id: String, _ summary: String, by login: String? = "sungho-lee", at time: String = "2026-09-29T06:00:00Z") -> String {
        #"{"__typename": "PullRequestCommit", "id": "PRC_\#(id)", "commit": {"oid": "\#(id)", "messageHeadline": "\#(summary)", "committedDate": "\#(time)", "#
            + #""author": {"name": "Sungho Lee", "user": \#(person(login))}}}"#
    }

    static func review(_ id: String, _ state: String, _ words: String, by author: String = "minji-park", at time: String = "2026-09-29T07:10:00Z") -> String {
        #"{"__typename": "PullRequestReview", "state": "\#(state)", "submittedAt": \#(state == "PENDING" ? "null" : "\"\(time)\""), \#(text(id, by: author, words))}"#
    }

    static func thread(_ id: String, review: String?, path: String = "Sources/Marker.swift", line: Int? = 31, first: Int? = nil, state: String = "SUBMITTED", outdated: Bool = false,
                       resolvedBy: String? = nil, subject: String = "LINE", comments: Int = 1, next: String? = nil,
                       at time: String = "2026-09-29T07:10:00Z") -> String {
        let all = (0 ..< comments).map { #"{"state": "\#(state)", \#(text("\(id)-\($0)", "Comment \($0)", at: time))}"# }.joined(separator: ",")
        func number(_ value: Int?) -> String { value.map(String.init) ?? "null" }
        return #"""
        {"id": "\#(id)", "isResolved": \#(resolvedBy != nil), "isOutdated": \#(outdated), "path": "\#(path)", "line": \#(outdated ? "null" : number(line)), "startLine": \#(outdated ? "null" : number(first)),
         "originalLine": \#(number(line)), "originalStartLine": \#(number(first)), "diffSide": "RIGHT", "startDiffSide": \#(first == nil ? "null" : "\"RIGHT\""), "subjectType": "\#(subject)",
         "viewerCanReply": true, "viewerCanResolve": \#(resolvedBy == nil), "viewerCanUnresolve": \#(resolvedBy != nil), "resolvedBy": \#(person(resolvedBy)),
         "start": {"nodes": [{"diffHunk": "@@ -20,6 +22,9 @@ final class Marker {\n a\n b\n-c\n+d\n+e\n+f", "pullRequestReview": \#(review.map { "{\"id\": \"\($0)\"}" } ?? "null"), "originalCommit": {"oid": "c1"}}]},
         "comments": {"totalCount": \#(next == nil ? comments : 5), "pageInfo": {"hasNextPage": \#(next != nil), "endCursor": \#(next.map { "\"\($0)\"" } ?? "null")}, "nodes": [\#(all)]}}
        """#
    }

    static func check(_ name: String, _ status: String, _ conclusion: String?, workflow: String? = "CI", id: Int = 9, event: String = "pull_request", app: Int? = nil,
                      at time: String = "2026-09-29T07:00:00Z") -> String {
        let run = workflow.map { #"{"databaseId": 77, "event": "\#(event)", "workflow": {"databaseId": \#(id), "name": "\#($0)"}}"# } ?? "null"
        return #"{"__typename": "CheckRun", "name": "\#(name)", "status": "\#(status)", "conclusion": \#(conclusion.map { "\"\($0)\"" } ?? "null"), "startedAt": "\#(time)", "#
            + #""completedAt": null, "permalink": "https://github.com/progresshans/powerlens/actions/runs/77/job/1", "checkSuite": {"app": \#(app.map { "{\"databaseId\": \($0)}" } ?? "null"), "workflowRun": \#(run)}}"#
    }

    static func file(_ path: String, _ kind: String = "MODIFIED", viewed: String = "UNVIEWED") -> String {
        #"{"path": "\#(path)", "additions": 3, "deletions": 1, "changeType": "\#(kind)", "viewerViewedState": "\#(viewed)"}"#
    }

    static func page(_ items: [String], next: String? = nil) -> String {
        #"{"totalCount": \#(items.count), "pageInfo": {"hasNextPage": \#(next != nil), "endCursor": \#(next.map { "\"\($0)\"" } ?? "null")}, "nodes": [\#(items.joined(separator: ","))]}"#
    }
}

/// A pull request's page on the stand-in.
private struct Board: Sendable {
    var row = PullRequestJSON(number: 15)
    var permission = "WRITE"
    var merging = ("MERGEABLE", "CLEAN")
    var pending = "[]"
    var checks: [String] = []
    var files: [String] = []
    /// By the cursor they come after ("" is the first page).
    var timeline: [String: String] = ["": Piece.page([])]
    var threads: [String: String] = ["": Piece.page([])]
    /// The next comments of a long conversation.
    var comments: [String: String] = [:]
    var commentResponse: String?
    var moreFiles: String?
    var moreChecks: String?
    var extra = ""
    var errors: String?
    /// The errors of the answer with the next checks.
    var checkErrors: String?

    var head: String {
        // The row's fields, and the page's own behind them.
        let own = """
        \(Piece.text("PR_15", by: "sungho-lee", "Recovery cleared the markers.")), "viewerCanReact": true, "locked": false, "baseRefOid": "b0",
        "mergeable": "\(merging.0)", "mergeStateStatus": "\(merging.1)", "isInMergeQueue": false, "additions": 31, "deletions": 5, "changedFiles": 3,
        "autoMergeRequest": null, "headRef": {"name": "fix/shortfall-markers"}, "mergeCommit": null, "mergedBy": null,
        "labels": {"nodes": [{"name": "bug", "color": "d73a4a", "description": "Something isn’t working"}, {"name": "menu bar", "color": "1d76db", "description": ""}]},
        "suggestedReviewers": [{"isAuthor": true, "isCommenter": false, "reviewer": {"login": "minji-park", "name": "Minji Park"}}, null],
        "pending": {"nodes": \(pending)},
        "checks": \(checks.isEmpty ? "null" : "{\"contexts\": \(Piece.page(checks, next: moreChecks == nil ? nil : "c2"))}"),
        "files": \(Piece.page(files, next: moreFiles == nil ? nil : "f2"))\(extra)
        """
        // A key may come once: the row's address, title and dates are the page's too.
        let row = row.text.trimmingCharacters(in: .whitespacesAndNewlines).dropLast()
            .replacing(#""url": "https://github.com/progresshans/powerlens/pull/\#(row.number)", "#, with: "").replacing(#""createdAt": "2026-09-29T06:00:00Z", "#, with: "")
            .replacing(#""author": \#(self.row.author), "#, with: "")
        return "\(row), \(own)}"
    }

    var client: (GitHubStandIn, GitHubClient) {
        let github = GitHubStandIn { [self] query, variables in
            let after = variables["after"] as? String ?? ""
            func part(_ name: String, _ body: String?) -> GitHubStandIn.Answer {
                .init(body: #"{"data": {"repository": {"pullRequest": {"\#(name)": \#(body ?? "null")}}}}"#)
            }
            return switch query {
            case "PullRequestDetails":
                .init(body: #"{"data": {\#(PullRequestJSON.viewer), "repository": {"nameWithOwner": "progresshans/powerlens", "viewerPermission": "\#(permission)", "pullRequest": \#(head)}}"#
                    + (errors.map { ", \"errors\": \($0)" } ?? "") + "}")
            case "PullRequestTimeline": part("timelineItems", timeline[after])
            case "PullRequestThreads": part("reviewThreads", threads[after])
            case "PullRequestComments": .init(body: commentResponse ?? #"{"data": {"t0": {"comments": \#(comments[variables["a0"] as? String ?? ""] ?? "null")}}}"#)
            case "PullRequestFiles": part("files", moreFiles)
            case "PullRequestChecks":
                .init(body: #"{"data": {"repository": {"pullRequest": {"checks": \#(checkErrors == nil ? moreChecks.map { "{\"contexts\": \($0)}" } ?? "null" : "null")}}}"#
                    + (checkErrors.map { ", \"errors\": \($0)" } ?? "") + "}")
            default: .init(status: 500, body: "{}")
            }
        }
        return (github, github.client())
    }

    func read() async throws -> PullRequestDetails {
        let (github, client) = client
        let details = try await client.pullRequestDetails(of: "progresshans/powerlens", number: row.number)
        withExtendedLifetime(github) {}
        return details
    }
}

@Suite("A pull request’s page", .hangGuard)
struct PullRequestDetailsTests {
    @Test func readsWhatThePanelShows() async throws {
        let details = try await Board(
            row: PullRequestJSON(number: 15, fork: true, asked: ["progresshans"], reviews: ["minji-park COMMENTED"], checks: ["SUCCESS": 1, "FAILURE": 1]),
            pending: #"[{"id": "PRR_mine", "body": "So far"}]"#,
            checks: [Piece.check("Unit tests", "COMPLETED", "SUCCESS"), Piece.check("Flow checks", "COMPLETED", "FAILURE")],
            files: [Piece.file("Sources/Marker.swift", viewed: "VIEWED"), Piece.file("Tests/MarkerTests.swift", "ADDED"), Piece.file("Old.swift", "DELETED", viewed: "DISMISSED")]).read()
        #expect(details.number == 15)
        #expect(details.repository == "progresshans/powerlens")
        #expect(details.pull.author.login == "sungho-lee")
        #expect(details.access == .write)
        #expect(details.description.id == "PR_15")
        #expect(details.description.html == "<p>Recovery cleared the markers.</p>")
        #expect(details.merging == .clean)
        #expect(details.baseCommit == "b0")
        #expect(details.pull.headRepository == "sungho-lee/powerlens")
        #expect(details.labels == [.init(name: "bug", color: "d73a4a", about: "Something isn’t working"), .init(name: "menu bar", color: "1d76db")])
        #expect(details.suggestions == [.init(person: HostingPerson(login: "minji-park", name: "Minji Park"), isAuthor: true)])
        #expect(details.pendingReview == .init(id: "PRR_mine", text: "So far"))
        #expect(details.files.map(\.viewed) == [.yes, .no, .changedSince])
        #expect(details.files.map(\.kind) == [.modified, .added, .deleted])
        #expect(details.checks?.map(\.outcome) == [.passed, .failed])
        #expect(details.pull.checks == ChecksSummary(passed: 1, failed: 1))
        #expect(details.pull.waitsOnYou)
        #expect(!details.isPartial)
    }

    @Test func readsHowChecksWent() async throws {
        func checks(_ all: String...) async throws -> [HostingCheck] { try #require(try await Board(checks: all).read().checks) }
        let read = try await checks(
            Piece.check("a", "COMPLETED", "TIMED_OUT"), Piece.check("b", "COMPLETED", "SKIPPED"), Piece.check("c", "IN_PROGRESS", nil), Piece.check("d", "QUEUED", nil),
            Piece.check("e", "COMPLETED", "NEUTRAL", workflow: nil),
            #"{"__typename": "StatusContext", "context": "preview/deploy", "state": "PENDING", "targetUrl": "https://example.com/1", "description": "Building", "createdAt": "2026-09-29T07:00:00Z"}"#)
        #expect(read.map(\.outcome) == [.failed, .skipped, .running, .waiting, .skipped, .running])
        #expect(read.map(\.note) == ["Timed out", "Skipped", nil, nil, nil, "Building"])
        #expect(read.first?.workflow == "CI")
        #expect(read.first?.run == 77)
        #expect(ChecksSummary(read) == ChecksSummary(passed: 0, failed: 1, pending: 3))
        // The workflow ran again for this commit: its last answer counts. One that another event started is one of its own.
        let twice = try await checks(Piece.check("Unit tests", "COMPLETED", "FAILURE"), Piece.check("Unit tests", "COMPLETED", "SUCCESS", at: "2026-09-29T08:00:00Z"),
                                     Piece.check("Unit tests", "COMPLETED", "FAILURE", event: "push"))
        #expect(twice.map(\.outcome) == [.passed, .failed])
        // A commit status with the name of a check is one of its own: both have to pass.
        let both = try await checks(Piece.check("preview", "COMPLETED", "FAILURE", workflow: nil),
                                    #"{"__typename": "StatusContext", "context": "preview", "state": "SUCCESS", "targetUrl": null, "description": null, "createdAt": "2026-09-29T09:00:00Z"}"#)
        #expect(both.map(\.outcome) == [.failed, .passed])
        // So is one of another app, and one of another workflow that's called the same.
        let apps = try await checks(Piece.check("build", "COMPLETED", "FAILURE", workflow: nil, app: 1861), Piece.check("build", "COMPLETED", "SUCCESS", workflow: nil, app: 8329, at: "2026-09-29T08:00:00Z"))
        #expect(apps.map(\.outcome) == [.failed, .passed])
        let workflows = try await checks(Piece.check("build", "COMPLETED", "FAILURE", id: 1), Piece.check("build", "COMPLETED", "SUCCESS", id: 2, at: "2026-09-29T08:00:00Z"))
        #expect(workflows.map(\.outcome) == [.failed, .passed])
        // One that waits may not say when it began: it's still the later one, wherever it stands in the answer.
        let failed = HostingCheck(name: "Unit tests", workflow: "CI", outcome: .failed, started: .now, run: 77, source: "9 pull_request")
        let waiting = HostingCheck(name: "Unit tests", workflow: "CI", outcome: .waiting, run: 78, source: "9 pull_request")
        #expect(HostingCheck.latest([failed, waiting]) == [waiting])
        #expect(HostingCheck.latest([waiting, failed]) == [waiting])
        // The earlier run was started again: that's the later one.
        var again = failed
        (again.outcome, again.started) = (.running, .now + 60)
        let passed = HostingCheck(name: "Unit tests", workflow: "CI", outcome: .passed, started: .now + 30, run: 78, source: "9 pull_request")
        #expect(HostingCheck.latest([again, passed]) == [again])
    }

    @Test func checksATokenCantReadAreUnknown() async throws {
        let details = try await Board(row: PullRequestJSON(number: 15, checks: nil), errors: #"""
        [{"type": "FORBIDDEN", "path": ["repository", "pullRequest", "statusCheckRollup"], "message": "Resource not accessible by personal access token"}]
        """#).read()
        #expect(details.checks == nil)
        #expect(details.pull.checks == nil)
        #expect(try await Board(row: PullRequestJSON(number: 15, checks: nil)).read().checks == [])
    }

    /// The rest of the page can come without them. No list of them isn't an empty one: the row's own counts are what's known.
    @Test func checksThatDidntComeAreUnknown() async throws {
        let failed = #"[{"type": "RESOURCE_LIMITS_EXCEEDED", "path": ["repository", "pullRequest", "checks"], "message": "Resource limits for this query exceeded."}]"#
        let row = PullRequestJSON(number: 15, checks: ["SUCCESS": 3, "FAILURE": 1])
        let details = try await Board(row: row, errors: failed).read()
        #expect(details.checks == nil && !details.isPartial)
        #expect(details.pull.checks == ChecksSummary(passed: 3, failed: 1))
        // The same for the ones after the first hundred.
        let (github, client) = Board(row: row, checks: [Piece.check("a", "COMPLETED", "SUCCESS")], moreChecks: Piece.page([]), checkErrors: failed).client
        let first = try await client.pullRequestDetails(of: "progresshans/powerlens", number: 15)
        #expect(first.checks?.count == 1 && first.isPartial && first.pull.checks == ChecksSummary(passed: 3, failed: 1))
        let all = try await client.rest(of: first)
        #expect(all.checks == nil && !all.isPartial && all.pull.checks == ChecksSummary(passed: 3, failed: 1))
        withExtendedLifetime(github) {}
    }

    @Test func incompleteCheckPagesCannotClearAFailure() async throws {
        let row = PullRequestJSON(number: 15, reviews: ["minji-park APPROVED"], checks: ["SUCCESS": 1, "FAILURE": 1])
        let pass = Piece.check("build", "COMPLETED", "SUCCESS")
        let malformed = [
            Piece.page(["null"]),
            Piece.page([pass], next: "c2"), // Repeated cursor.
            #"{"nodes": [], "pageInfo": {"hasNextPage": true, "endCursor": null}}"#,
            #"{"nodes": null, "pageInfo": {"hasNextPage": false}}"#,
            #"{"nodes": []}"#,
        ]
        for page in malformed {
            let (github, client) = Board(row: row, checks: [pass], moreChecks: page).client
            let first = try await client.pullRequestDetails(of: "progresshans/powerlens", number: 15)
            let result = try await client.rest(of: first)
            #expect(!result.isPartial && result.checks == nil)
            #expect(result.pull.checks == ChecksSummary(passed: 1, failed: 1))
            #expect(result.pull.standing == .failing)
            withExtendedLifetime(github) {}
        }
        for checks in [[], [pass, "null"]] {
            let result = try await Board(row: row, checks: checks).read()
            #expect(result.checks == nil)
            #expect(result.pull.standing == .failing)
        }
    }

    @Test func checksRefusedAndNoChecksHaveDifferentStanding() async throws {
        let row = PullRequestJSON(number: 15, reviews: ["minji-park APPROVED"], checks: nil)
        let error = #"[{"type":"FORBIDDEN","path":["repository","pullRequest","checks","contexts"],"message":"Unavailable"}]"#
        let unknown = try await Board(row: row, errors: error).read()
        #expect(unknown.checks == nil && unknown.pull.checks == nil)
        #expect(unknown.pull.standing == .waiting)
        let empty = try await Board(row: row).read()
        #expect(empty.checks == [] && empty.pull.checks == ChecksSummary())
        #expect(empty.pull.standing == .ready)
        let incomplete = try await Board(row: row, checks: ["null"]).read()
        #expect(incomplete.pull.checkState == .unknown && incomplete.pull.standing == .waiting)
    }

    @Test func aPartialListCannotDeclareAnApprovedPullRequestReady() async throws {
        let row = PullRequestJSON(number: 15, reviews: ["minji-park APPROVED"], checks: nil)
        let last = Piece.page([Piece.check("flow", "COMPLETED", "FAILURE")])
        let (github, client) = Board(row: row, checks: [Piece.check("build", "COMPLETED", "SUCCESS")], moreChecks: last).client
        let first = try await client.pullRequestDetails(of: "progresshans/powerlens", number: 15)
        #expect(first.isPartial && first.completeChecks == nil)
        #expect(first.pull.checkState == .unknown && first.pull.standing == .waiting)
        let result = try await client.rest(of: first)
        #expect(result.completeChecks?.count == 2)
        #expect(result.pull.checkState == .failing(1) && result.pull.standing == .failing)
        withExtendedLifetime(github) {}
    }

    @Test func saysWhetherItCanGoIn() async throws {
        func merging(_ mergeable: String, _ status: String) async throws -> PullRequestDetails.Merging { try await Board(merging: (mergeable, status)).read().merging }
        #expect(try await merging("CONFLICTING", "DIRTY") == .conflicts)
        #expect(try await merging("UNKNOWN", "UNKNOWN") == .unknown)
        #expect(try await merging("MERGEABLE", "BLOCKED") == .blocked)
        #expect(try await merging("MERGEABLE", "BEHIND") == .behind)
        #expect(try await merging("MERGEABLE", "UNSTABLE") == .clean)
        #expect(try await Board(permission: "TRIAGE").read().access == .triage)
        #expect(try await Board(permission: "READ").read().access == .read)
        let ordered: [PullRequestDetails.Access] = [.write, .read, .triage].sorted()
        #expect(ordered == [.read, .triage, .write])
    }

    @Test func tellsWhatHappened() async throws {
        let details = try await Board(timeline: ["": Piece.page([
            Piece.commit("c1", "Keep the markers"), Piece.commit("c2", "Tests"), Piece.commit("c3", "By someone else", by: nil),
            Piece.event("ReviewRequestedEvent", "e1", #""requestedReviewer": {"__typename": "User", "login": "minji-park", "name": "Minji Park"}"#),
            Piece.event("ReviewRequestedEvent", "e2", #""requestedReviewer": null"#, at: "2026-09-29T07:00:03Z"),
            Piece.event("HeadRefForcePushedEvent", "e3", #""beforeCommit": {"oid": "a1"}, "afterCommit": {"oid": "a2"}"#),
            #"{"__typename": "IssueComment", \#(Piece.text("IC_1", "Which release?"))}"#,
            Piece.review("PRR_1", "APPROVED", ""), Piece.review("PRR_2", "PENDING", "mine"),
            Piece.event("RenamedTitleEvent", "e4", #""previousTitle": "A", "currentTitle": "B""#), Piece.event("SomethingNewEvent", "e5", ""),
            Piece.event("ReviewDismissedEvent", "e6", #""dismissalMessage": "", "review": {"author": {"login": "minji-park", "name": "Minji Park"}}"#),
            Piece.event("MergedEvent", "e7", #""mergeRefName": "develop", "commit": {"oid": "m1"}"#), Piece.event("ClosedEvent", "e8", ""), Piece.event("HeadRefDeletedEvent", "e9", ""),
        ])]).read()
        let minji = HostingPerson(login: "minji-park", name: "Minji Park")
        #expect(details.commits.map(\.summary) == ["Keep the markers", "Tests", "By someone else"])
        let kinds = details.timeline.map(\.kind)
        try #require(kinds.count == 10)
        guard case .commits(let first) = kinds[0], case .commits(let second) = kinds[1] else { Issue.record("no commits"); return }
        #expect(first.map(\.id) == ["c1", "c2"])
        #expect(second.first?.author.login == "Sungho Lee")
        // Asked for in one go: one line. A team has no name here.
        #expect(kinds[2] == .askedForReview([minji], teams: 1))
        #expect(kinds[3] == .forcePushed(from: "a1", to: "a2"))
        guard case .comment(let comment) = kinds[4], case .review(_, .approved) = kinds[5] else { Issue.record("no comment"); return }
        #expect(comment.author == minji)
        // (Your own review that isn't sent isn't part of the conversation, nor is a kind of event Kaern doesn't know.)
        #expect(kinds[6] == .renamed(from: "A", to: "B"))
        #expect(kinds[7] == .dismissedReview(of: minji, message: nil))
        // Merging closes it, too: one line.
        #expect(kinds[8] == .merged(commit: "m1", into: "develop"))
        #expect(kinds[9] == .deletedBranch)
    }

    @Test func readsThreads() async throws {
        let details = try await Board(threads: ["": Piece.page([
            Piece.thread("T1", review: "PRR_1", line: 31, first: 27), Piece.thread("T2", review: "PRR_1", line: 12, outdated: true, resolvedBy: "minji-park", comments: 3),
            Piece.thread("T3", review: "PRR_mine", state: "PENDING"), Piece.thread("T4", review: nil, line: nil, subject: "FILE"),
        ])]).read()
        try #require(details.threads.count == 4)
        let (lines, old, mine, file) = (details.threads[0], details.threads[1], details.threads[2], details.threads[3])
        #expect(lines.line == 31 && lines.firstLine == 27 && lines.side == .new)
        #expect(lines.canResolve && !lines.canReopen && lines.canReply)
        #expect(lines.originalCommit == "c1")
        #expect(old.isOutdated && old.line == nil && old.originalLine == 12)
        #expect(old.isResolved && old.resolvedBy?.login == "minji-park" && old.commentCount == 3)
        #expect(mine.isPending && !lines.isPending)
        #expect(file.isOnFile && file.line == nil)
        #expect(details.pendingThreads.map(\.id) == ["T3"])
        #expect(details.sharedThreads.map(\.id) == ["T1", "T2", "T4"])
        // The lines it names, or the last few, with their numbers.
        #expect(lines.excerpt()?.lines.map(\.text) == ["b", "c", "d", "e", "f"])
        #expect(lines.excerpt(usual: 2, most: 3)?.lines.map(\.newNumber) == [24, 25, 26])
        let last = try #require(old.excerpt())
        #expect(last.lines.map(\.text) == ["c", "d", "e", "f"])
        #expect(last.lines.map(\.kind) == [.deletion, .addition, .addition, .addition])
        #expect(last.lines.map(\.oldNumber) == [22, nil, nil, nil] && last.lines.map(\.id) == [0, 1, 2, 3])
        #expect(old.excerpt(usual: 2)?.lines.count == 2)
        #expect(file.excerpt() == nil)
    }

    @Test func putsThreadsUnderTheirReviews() async throws {
        let details = try await Board(
            timeline: ["": Piece.page([
                Piece.review("PRR_1", "CHANGES_REQUESTED", "Two things."), Piece.review("PRR_2", "COMMENTED", "", at: "2026-09-29T07:20:00Z"),
                Piece.review("PRR_3", "COMMENTED", "", at: "2026-09-29T07:30:00Z"), Piece.review("PRR_4", "APPROVED", "", at: "2026-09-29T09:00:00Z"),
            ])],
            threads: ["": Piece.page([Piece.thread("T1", review: "PRR_1"), Piece.thread("T2", review: "PRR_1"), Piece.thread("T3", review: "PRR_3"),
                                      Piece.thread("T4", review: "PRR_gone", at: "2026-09-29T08:00:00Z"), Piece.thread("T5", review: "PRR_mine", state: "PENDING")])]).read()
        // PRR_2 only holds an answer in another thread. T4's review isn't there: it stands for itself, at its time.
        #expect(details.conversation.map { $0.threads.map(\.id) } == [["T1", "T2"], ["T3"], ["T4"], []])
        #expect(details.conversation.map(\.id) == ["PRR_1", "PRR_3", "thread:T4", "PRR_4"])
    }

    /// A conversation with more comments than come with it: all of them are read, and a review that was begun waits for them.
    @Test func readsAllOfALongConversation() async throws {
        func said(_ id: String, _ state: String = "SUBMITTED") -> String { #"{"state": "\#(state)", \#(Piece.text(id))}"# }
        let board = Board(
            pending: #"[{"id": "PRR_mine", "body": ""}]"#, timeline: ["": Piece.page([Piece.review("PRR_1", "COMMENTED", "")])],
            threads: ["": Piece.page([Piece.thread("T1", review: "PRR_1", comments: 2, next: "m2"), Piece.thread("T2", review: "PRR_1")])],
            comments: ["m2": Piece.page([said("T1-1"), said("T1-2")], next: "m3"), "m3": Piece.page([said("T1-3"), said("T1-4", "PENDING")])])
        let (github, client) = board.client
        var details = try await client.pullRequestDetails(of: "progresshans/powerlens", number: 15)
        #expect(details.isPartial && !details.isReviewComplete && !details.hasMoreConversation, "an answer that waits may be further down")
        details = try await client.rest(of: details)
        #expect(details.isPartial && details.threads[0].comments.map(\.id) == ["T1-0", "T1-1", "T1-2"])
        details = try await client.rest(of: details)
        #expect(!details.isPartial && details.isReviewComplete)
        #expect(details.threads[0].comments.map(\.id) == ["T1-0", "T1-1", "T1-2", "T1-3", "T1-4"] && details.threads[0].comments.last?.isPending == true)
        #expect(details.threads[0].commentCount == 5 && details.threads[1].comments.count == 1)
        // Only the resolution changes, even if the request started with a partial conversation.
        var again = try await client.pullRequestDetails(of: "progresshans/powerlens", number: 15).threads[0]
        again.isResolved = true
        details.setResolution(again.resolution, thread: again.id)
        #expect(details.threads[0].isResolved && details.threads[0].comments.count == 5 && !details.isPartial)
        withExtendedLifetime(github) {}
    }

    @Test func missingOrIncompleteCommentPagesNeverFinishAReview() async throws {
        let responses = [
            #"{"data":{"t0":null},"errors":[{"type":"RESOURCE_LIMITS_EXCEEDED","path":["t0"],"message":"Incomplete"}]}"#,
            #"{"data":{}}"#,
            #"{"data":{"t0":{"comments":null}}}"#,
            #"{"data":{"t0":{"comments":{"nodes":[null],"pageInfo":{"hasNextPage":false}}}}}"#,
            #"{"data":{"t0":{"comments":{"nodes":[],"pageInfo":{"hasNextPage":true,"endCursor":"m2"}}}}}"#,
            #"{"data":{"t0":{"comments":{"nodes":[],"pageInfo":{"hasNextPage":true,"endCursor":null}}}}}"#,
            #"{"data":{"t0":{"comments":{"nodes":[],"pageInfo":{"hasNextPage":false}}}}}"#,
        ]
        for response in responses {
            let board = Board(pending: #"[{"id":"PRR_mine","body":""}]"#,
                              threads: ["": Piece.page([Piece.thread("T1", review: "PRR_1", comments: 2, next: "m2")])],
                              commentResponse: response)
            let (github, client) = board.client
            let details = try await client.pullRequestDetails(of: "progresshans/powerlens", number: 15)
            await #expect(throws: HostingProblem.self) { try await client.rest(of: details) }
            #expect(details.reviewSnapshot == nil && details.threads.first?.next == "m2")
            withExtendedLifetime(github) {}
        }
    }

    @Test func aFailureOnThePendingReviewIsNotAnEmptyReview() async {
        let error = #"[{"path":["repository","pullRequest","pending"],"message":"Could not read review"}]"#
        await #expect(throws: HostingProblem.failed("Could not read review")) { try await Board(errors: error).read() }
        await #expect(throws: HostingProblem.self) { try await Board(pending: "[null]").read() }
    }

    @Test func readsTheRestOfALongOne() async throws {
        let board = Board(
            pending: #"[{"id": "PRR_mine", "body": ""}]"#, checks: [Piece.check("a", "COMPLETED", "SUCCESS")], files: [Piece.file("A.swift")],
            timeline: ["": Piece.page([Piece.commit("c1", "One")], next: "t2"), "t2": Piece.page([Piece.commit("c2", "Two"), Piece.review("PRR_1", "COMMENTED", "Hm")], next: "t3"),
                       "t3": Piece.page([#"{"__typename": "IssueComment", \#(Piece.text("IC_1"))}"#])],
            threads: ["": Piece.page([Piece.thread("T1", review: "PRR_1")], next: "h2"), "h2": Piece.page([Piece.thread("T1", review: "PRR_1"), Piece.thread("T2", review: "PRR_1")])],
            moreFiles: Piece.page([Piece.file("B.swift")]), moreChecks: Piece.page([Piece.check("b", "COMPLETED", "FAILURE")]))
        let (github, client) = board.client
        var details = try await client.pullRequestDetails(of: "progresshans/powerlens", number: 15)
        #expect(details.isPartial && details.hasMoreConversation)
        #expect(!details.isReviewComplete, "some of its comments may still come")
        // Its review comes with the next page: the thread waits for it.
        #expect(details.conversation.map(\.id) == ["PRC_c1"])
        details = try await client.rest(of: details)
        #expect(details.isPartial && details.isReviewComplete, "only the timeline goes on")
        #expect(details.files.map(\.path) == ["A.swift", "B.swift"])
        #expect(details.checks?.map(\.name) == ["a", "b"])
        #expect(details.pull.checks == ChecksSummary(passed: 1, failed: 1), "all of them are here now")
        #expect(details.threads.map(\.id) == ["T1", "T2"])
        details = try await client.rest(of: details)
        #expect(!details.isPartial)
        // The commits the pages split are one line again.
        #expect(details.conversation.map(\.id) == ["PRC_c1", "PRR_1", "IC_1"])
        #expect(details.commits.map(\.id) == ["c1", "c2"])
        withExtendedLifetime(github) {}
    }

    @Test func readsReactionsAndHiddenComments() async throws {
        let details = try await Board(timeline: ["": Piece.page([
            #"{"__typename": "IssueComment", \#(Piece.text("IC_1").replacing(#""reactionGroups": []"#, with: #""reactionGroups": [{"content": "THUMBS_UP", "viewerHasReacted": true, "reactors": {"totalCount": 2, "nodes": [{"login": "review-bot"}, null]}}, {"content": "HEART", "viewerHasReacted": false, "reactors": {"totalCount": 0, "nodes": []}}, {"content": "NEW_ONE", "viewerHasReacted": false, "reactors": {"totalCount": 1, "nodes": []}}]"#).replacing(#""isMinimized": false, "minimizedReason": null"#, with: #""isMinimized": true, "minimizedReason": "OUTDATED""#))}"#,
        ])]).read()
        guard case .comment(let comment)? = details.timeline.first?.kind else { Issue.record("no comment"); return }
        #expect(comment.reactions == [HostingReaction(kind: .thumbsUp, count: 2, isYours: true, people: [HostingPerson(login: "review-bot")])])
        #expect(comment.hiddenAs == "outdated")
    }

    @Test func saysWhyThereIsNone() async throws {
        let github = GitHubStandIn { query, _ in
            GitHubStandIn.Answer(body: query == "PullRequestDetails"
                ? #"{"data": {\#(PullRequestJSON.viewer), "repository": {"nameWithOwner": "a/b", "viewerPermission": "READ", "pullRequest": null}}, "errors": [{"type": "NOT_FOUND", "message": "Could not resolve to a PullRequest with the number of 99."}]}"#
                : #"{"data": {"repository": {"pullRequest": null}}, "errors": [{"type": "NOT_FOUND", "message": "Could not resolve"}]}"#)
        }
        await #expect(throws: HostingProblem.notFound) { try await github.client().pullRequestDetails(of: "a/b", number: 99) }
        await #expect(throws: HostingProblem.notFound) { try await github.client().pullRequestDetails(of: "nonsense", number: 1) }
    }

    @Test func keepsWhatItRead() async throws {
        let details = try await Board(
            checks: [Piece.check("a", "COMPLETED", "SUCCESS")], files: [Piece.file("A.swift")],
            timeline: ["": Piece.page([Piece.commit("c1", "One"), Piece.review("PRR_1", "APPROVED", "Good"), Piece.event("ClosedEvent", "e1", "")])],
            threads: ["": Piece.page([Piece.thread("T1", review: "PRR_1")])]).read()
        let data = try JSONEncoder().encode(details)
        #expect(try JSONDecoder().decode(PullRequestDetails.self, from: data) == details)
    }
}
