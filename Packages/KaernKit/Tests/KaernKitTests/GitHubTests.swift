import Foundation
import Testing
@testable import KaernKit

/// A stand-in for GitHub's GraphQL API. Each one has a host name of its own, so tests that run at the same time don't
/// answer each other's requests.
final class GitHubStandIn: Sendable {
    struct Answer {
        var status = 200
        var headers: [String: String] = [:]
        var body: String
    }

    let host = "github-\(UUID().uuidString.lowercased()).test"

    /// `answer` gets the name of the query or mutation and its variables.
    init(_ answer: @escaping @Sendable (String, [String: Any]) -> Answer) {
        Self.lock.withLock { Self.answers[host] = { _, name, variables in answer(name, variables) } }
    }

    /// The same with the request, for its headers. A form's fields are its variables.
    init(requests answer: @escaping @Sendable (URLRequest, String, [String: Any]) -> Answer) {
        Self.lock.withLock { Self.answers[host] = answer }
    }

    deinit { _ = Self.lock.withLock { Self.answers.removeValue(forKey: host) } }

    var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Requests.self]
        return URLSession(configuration: configuration)
    }

    func client(token: String = "ghp_test") -> GitHubClient {
        var client = GitHubClient(baseURL: GitHubClient.apiURL(for: host), token: token)
        client.session = session
        return client
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: @Sendable (URLRequest, String, [String: Any]) -> Answer] = [:]

    private final class Requests: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            guard let url = request.url, let host = url.host(), let answer = lock.withLock({ answers[host] }) else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
                return
            }
            var data = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let read = stream.read(&buffer, maxLength: buffer.count), read > 0 { data.append(buffer, count: read) }
                stream.close()
            }
            let isForm = request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded"
            let body = isForm ? Self.form(data) : (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let query = body["query"] as? String ?? ""
            // The REST API's requests go by their method and path: "DELETE repos/a/b/pulls/1/requested_reviewers".
            let isGraphQL = url.path() == "/api/graphql"
            let name = isGraphQL ? query.firstMatch(of: /^(?:query|mutation) (\w+)/).map { String($0.1) } ?? ""
                : "\(request.httpMethod ?? "") \(url.path().replacing("/api/v3/", with: ""))"
            let reply = answer(request, name, isGraphQL ? body["variables"] as? [String: Any] ?? [:] : body)
            let isRight = (!isGraphQL || request.httpMethod == "POST") && (isForm || request.value(forHTTPHeaderField: "Authorization") != nil)
            let response = HTTPURLResponse(url: url, statusCode: isRight ? reply.status : 404, httpVersion: nil, headerFields: reply.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        private static func form(_ data: Data) -> [String: Any] {
            var components = URLComponents()
            components.percentEncodedQuery = String(decoding: data, as: UTF8.self)
            return Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        }
    }
}

/// A pull request as GitHub's answer has it.
struct PullRequestJSON {
    var number: Int
    var title = "fix: keep shortfall markers after recovery"
    var state = "OPEN"
    var draft = false
    var updated = "2026-09-29T08:20:00Z"
    var author = #"{"login": "sungho-lee", "name": "Sungho Lee"}"#
    var yours = false
    var fork = false
    var decision = "null"
    /// Logins asked for a review; "?" is a team (or anyone the token can't see).
    var asked: [String] = []
    /// "login STATE".
    var reviews: [String] = []
    var checks: [String: Int]? = ["SUCCESS": 4]

    var text: String {
        func person(_ login: String) -> String { #"{"__typename": "User", "login": "\#(login)", "name": null}"# }
        func review(_ line: String) -> String {
            let parts = line.split(separator: " ").map(String.init)
            return #"{"state": "\#(parts[1])", "author": \#(person(parts[0]))}"#
        }
        let opinions = reviews.filter { !$0.hasSuffix("COMMENTED") }
        let counts = (checks ?? [:]).map { #"{"state": "\#($0.key)", "count": \#($0.value)}"# }.joined(separator: ",")
        let rollup = checks == nil ? "null" : #"{"contexts": {"checkRunCountsByState": [\#(counts)], "statusContextCountsByState": null}}"#
        let ended = state == "OPEN" ? "null" : #""2026-09-30T10:00:00Z""#
        return """
        {"number": \(number), "title": "\(title)", "url": "https://github.com/progresshans/powerlens/pull/\(number)", "state": "\(state)",
         "isDraft": \(draft), "createdAt": "2026-09-29T06:00:00Z", "updatedAt": "\(updated)", "closedAt": \(ended),
         "mergedAt": \(state == "MERGED" ? ended : "null"), "author": \(author), "viewerDidAuthor": \(yours), "isCrossRepository": \(fork),
         "headRefName": "fix/shortfall-markers", "headRefOid": "abc", "baseRefName": "develop",
         "headRepositoryOwner": {"login": "sungho-lee"}, "headRepository": {"nameWithOwner": "sungho-lee/powerlens"}, "reviewDecision": \(decision),
         "reviewRequests": {"nodes": [\(asked.map { $0 == "?" ? #"{"requestedReviewer": null}"# : #"{"requestedReviewer": \#(person($0))}"# }.joined(separator: ","))]},
         "latestReviews": {"nodes": [\(reviews.map(review).joined(separator: ","))]},
         "latestOpinionatedReviews": {"nodes": [\(opinions.map(review).joined(separator: ","))]},
         "statusCheckRollup": \(rollup)}
        """
    }

    static let viewer = #""viewer": {"login": "progresshans", "name": "Han Hyeonjin"}"#

    static func list(_ open: [PullRequestJSON], total: Int? = nil, next: String? = nil, errors: String? = nil) -> GitHubStandIn.Answer {
        GitHubStandIn.Answer(body: """
        {"data": {\(viewer), "repository": {"nameWithOwner": "progresshans/powerlens", "defaultBranchRef": {"name": "develop"},
          "open": \(connection(open, total: total, next: next)), "closed": {"totalCount": 3}}}\(errors.map { ", \"errors\": \($0)" } ?? "")}
        """)
    }

    static func connection(_ items: [PullRequestJSON], total: Int? = nil, next: String? = nil) -> String {
        #"{"totalCount": \#(total ?? items.count), "pageInfo": {"hasNextPage": \#(next != nil), "endCursor": \#(next.map { "\"\($0)\"" } ?? "null")}, "#
            + #""nodes": [\#(items.map(\.text).joined(separator: ","))]}"#
    }

    static func search(yours: [PullRequestJSON], waiting: [PullRequestJSON], waitingTotal: Int? = nil) -> GitHubStandIn.Answer {
        GitHubStandIn.Answer(body: #"{"data": {\#(viewer), "yours": {"issueCount": \#(yours.count), "nodes": [\#(yours.map(\.text).joined(separator: ","))]}, "#
            + #""waiting": {"issueCount": \#(waitingTotal ?? waiting.count), "nodes": [\#(waiting.map(\.text).joined(separator: ","))]}}}"#)
    }
}

@Suite("GitHub pull requests", .hangGuard)
struct GitHubTests {
    private static func list(_ open: PullRequestJSON...) async throws -> PullRequestList {
        let github = GitHubStandIn { _, _ in PullRequestJSON.list(open) }
        return try await github.client().pullRequests(of: "progresshans/powerlens")
    }

    private static func one(_ json: PullRequestJSON) async throws -> PullRequest {
        try #require(try await list(json).open.items.first)
    }

    @Test func readsAPullRequest() async throws {
        let list = try await Self.list(PullRequestJSON(number: 15, fork: true, asked: ["progresshans"], reviews: ["minji-park APPROVED"]))
        #expect(list.repository == "progresshans/powerlens")
        #expect(list.defaultBranch == "develop")
        #expect(list.viewer.displayName == "Han Hyeonjin")
        #expect(list.closedTotal == 3)
        #expect(list.open.total == 1 && list.open.next == nil)
        let pull = try #require(list.open.items.first)
        #expect(pull.number == 15 && pull.isOpen && !pull.isDraft && !pull.isYours)
        #expect(pull.author.displayName == "Sungho Lee")
        #expect(pull.headLabel == "sungho-lee:fix/shortfall-markers")
        #expect(pull.suggestedLocalBranch == "pr/15-shortfall-markers")
        #expect(pull.baseBranch == "develop")
        #expect(pull.checks == ChecksSummary(passed: 4))
        #expect(pull.reviewers.map(\.person.login) == ["progresshans", "minji-park"])
        #expect(pull.reviewers.map(\.verdict) == [.requested, .approved])
        // Asked for your review: that comes before what others said.
        #expect(pull.review == .waitingOnYou && pull.waitsOnYou)
        #expect(pull.created == Date(timeIntervalSince1970: 1_790_661_600))
    }

    @Test func anAccountThatWasDeletedIsAGhost() async throws {
        #expect(try await Self.one(PullRequestJSON(number: 1, author: "null")).author.login == "ghost")
    }

    @Test func countsChecks() async throws {
        let mixed = try await Self.one(PullRequestJSON(number: 1, checks: [
            "SUCCESS": 2, "FAILURE": 1, "TIMED_OUT": 1, "CANCELLED": 1, "IN_PROGRESS": 1, "QUEUED": 1, "SKIPPED": 5, "NEUTRAL": 1,
        ]))
        #expect(mixed.checks == ChecksSummary(passed: 2, failed: 3, pending: 2))
        #expect(mixed.checks?.total == 7)
        // No checks at all.
        #expect(try await Self.one(PullRequestJSON(number: 1, checks: nil)).checks == ChecksSummary())
    }

    /// A fine-grained token gets everything but the checks, with an error for each: they're unknown then, not missing.
    @Test func checksATokenCantReadAreUnknown() async throws {
        let github = GitHubStandIn { _, _ in
            PullRequestJSON.list([PullRequestJSON(number: 1, yours: true, checks: nil)], errors: """
            [{"type": "FORBIDDEN", "path": ["repository", "open", "nodes", 0, "statusCheckRollup"], "message": "Resource not accessible by personal access token"}]
            """)
        }
        let pull = try #require(try await github.client().pullRequests(of: "a/b").open.items.first)
        #expect(pull.checks == nil)
        #expect(pull.standing == .waiting)
    }

    @Test func saysWhatTheReviewsComeTo() async throws {
        func review(_ json: PullRequestJSON) async throws -> ReviewSummary { try await Self.one(json).review }
        #expect(try await review(PullRequestJSON(number: 1)) == .noReviews)
        #expect(try await review(PullRequestJSON(number: 1, asked: ["PROGRESSHANS"])) == .waitingOnYou)
        #expect(try await review(PullRequestJSON(number: 1, asked: ["minji-park"])) == .waitingForReview)
        #expect(try await review(PullRequestJSON(number: 1, reviews: ["a APPROVED", "b CHANGES_REQUESTED"])) == .changesRequested)
        #expect(try await review(PullRequestJSON(number: 1, asked: ["c"], reviews: ["a APPROVED"])) == .approved)
        // The branch's rules want another approval.
        #expect(try await review(PullRequestJSON(number: 1, decision: "\"REVIEW_REQUIRED\"", reviews: ["a APPROVED"])) == .waitingForReview)
        #expect(try await review(PullRequestJSON(number: 1, reviews: ["a DISMISSED"])) == .noReviews)
        #expect(try await review(PullRequestJSON(number: 1, reviews: ["review-bot COMMENTED"])) == .commented)
        // The author's answers to a review are reviews on GitHub.
        #expect(try await review(PullRequestJSON(number: 1, reviews: ["sungho-lee COMMENTED"])) == .noReviews)
        // Nobody is waited for once it's merged or closed.
        #expect(try await review(PullRequestJSON(number: 1, state: "MERGED", decision: "\"REVIEW_REQUIRED\"", asked: ["progresshans"])) == .noReviews)
        #expect(try await review(PullRequestJSON(number: 1, state: "MERGED", reviews: ["a APPROVED"])) == .approved)
    }

    @Test func saysWhereAPullRequestStands() async throws {
        func standing(_ json: PullRequestJSON) async throws -> PullRequest.Standing { try await Self.one(json).standing }
        #expect(try await standing(PullRequestJSON(number: 1, checks: ["FAILURE": 1, "SUCCESS": 3])) == .failing)
        #expect(try await standing(PullRequestJSON(number: 1, reviews: ["a CHANGES_REQUESTED"])) == .failing)
        #expect(try await standing(PullRequestJSON(number: 1, reviews: ["a APPROVED"])) == .ready)
        #expect(try await standing(PullRequestJSON(number: 1, reviews: ["a APPROVED"], checks: ["IN_PROGRESS": 1])) == .waiting)
        // Someone else's that nobody reviewed waits; yours, with nobody asked and no rule that wants a review, doesn't.
        #expect(try await standing(PullRequestJSON(number: 1)) == .waiting)
        #expect(try await standing(PullRequestJSON(number: 1, yours: true)) == .ready)
        #expect(try await standing(PullRequestJSON(number: 1, yours: true, reviews: ["review-bot COMMENTED"])) == .ready)
        #expect(try await standing(PullRequestJSON(number: 1, yours: true, asked: ["a"])) == .waiting)
        #expect(try await standing(PullRequestJSON(number: 1, yours: true, decision: "\"REVIEW_REQUIRED\"")) == .waiting)
        #expect(try await standing(PullRequestJSON(number: 1, yours: true, checks: ["QUEUED": 1])) == .waiting)
        #expect(try await standing(PullRequestJSON(number: 1, draft: true, yours: true)) == .draft)
        #expect(try await standing(PullRequestJSON(number: 1, draft: true, checks: ["FAILURE": 1])) == .failing)
        #expect(try await standing(PullRequestJSON(number: 1, state: "MERGED", checks: ["FAILURE": 1])) == .merged)
        #expect(try await standing(PullRequestJSON(number: 1, state: "CLOSED")) == .closed)
    }

    @Test func findsByNumberTitleAuthorAndBranch() async throws {
        let pull = try await Self.one(PullRequestJSON(number: 152, title: "fix: keep markers"))
        for text in ["", " ", "15", "#15", "#152", "MARKERS", "sungho", "Sungho L", "shortfall"] { #expect(pull.matches(text), "\(text)") }
        for text in ["#52", "52", "minji", "#"] { #expect(pull.matches(text) == (text == "#"), "\(text)") }
    }

    /// More are open than one page: yours and the ones waiting on you are searched for, and counted once.
    @Test func searchesForYoursBeyondAPage() async throws {
        let github = GitHubStandIn { name, variables in
            if name == "YourPullRequests" {
                guard variables["yours"] as? String == "repo:progresshans/powerlens is:pr is:open author:@me sort:updated-desc" else {
                    return GitHubStandIn.Answer(status: 502, body: "")
                }
                return PullRequestJSON.search(yours: [PullRequestJSON(number: 3, yours: true), PullRequestJSON(number: 90, yours: true)],
                                              waiting: [PullRequestJSON(number: 4, updated: "2026-09-01T00:00:00Z", asked: ["progresshans"])])
            }
            #expect(name == "PullRequests")
            return PullRequestJSON.list([PullRequestJSON(number: 90, yours: true), PullRequestJSON(number: 89)], total: 120, next: "after-89")
        }
        // With the name the last list had, an old one of the repository, or none.
        for name in ["progresshans/powerlens", "progresshans/old-name", nil] {
            let list = try await github.client().pullRequests(of: "progresshans/powerlens", searching: name)
            #expect(list.open.total == 120 && list.open.next == "after-89")
            #expect(list.open.items.map(\.number) == [90, 89])
            #expect(list.beyond.map(\.number) == [3, 4])
            #expect(list.beyond.map(\.waitsOnYou) == [false, true])
            #expect(list.yoursTotal == nil && list.waitingTotal == nil, "all of them are here")
        }
    }

    /// Hundreds wait on some reviewers: the last updated are read, and how many there are.
    @Test func saysHowManyWaitWhenTheyreMany() async throws {
        let github = GitHubStandIn { name, _ in
            name == "YourPullRequests" ? PullRequestJSON.search(yours: [], waiting: (1 ... 30).map { PullRequestJSON(number: $0, asked: ["progresshans"]) }, waitingTotal: 133)
                : PullRequestJSON.list([PullRequestJSON(number: 200)], total: 240, next: "x")
        }
        let list = try await github.client().pullRequests(of: "a/b")
        #expect(list.beyond.count == 30 && list.waitingTotal == 133 && list.yoursTotal == nil)
        let name = GitHubRepositoryName(host: "github.com", owner: "a", name: "b")
        #expect(name.waitingPage?.absoluteString == "https://github.com/a/b/pulls?q=is:open%20is:pr%20review-requested:@me")
        withExtendedLifetime(github) {}
    }

    /// The next pages bring some of the ones that were searched for: each is there once, with what the search knew.
    @Test func countsEachOnceWithMorePages() throws {
        func pull(_ number: Int, _ review: ReviewSummary = .noReviews, team: Bool = false, yours: Bool = false) -> PullRequest {
            PullRequest(number: number, title: "\(number)", page: URL(string: "https://github.com")!, state: .open, isDraft: false, created: .distantPast, updated: .distantPast,
                        author: HostingPerson(login: "a"), isYours: yours, isFromFork: false, headBranch: "x", headCommit: "c", baseBranch: "develop", checks: nil,
                        reviewers: [], review: review, asksTeam: team)
        }
        let list = PullRequestList(repository: "a/b", viewer: HostingPerson(login: "you"), open: PullRequestPage(items: [pull(9), pull(8, .waitingOnYou, team: true)], total: 5, next: "x"),
                                   beyond: [pull(3, yours: true), pull(4, .waitingOnYou, team: true), pull(1, yours: true)])
        let more = list.appending(PullRequestPage(items: [pull(8, .waitingForReview, team: true), pull(4, .waitingForReview, team: true), pull(3, yours: true)], total: 5, next: "y"))
        #expect(more.open.items.map(\.number) == [9, 8, 4, 3] && more.open.next == "y")
        #expect(more.beyond.map(\.number) == [1])
        #expect(more.open.items.map(\.waitsOnYou) == [false, true, true, false])
    }

    /// Whether a team that's asked is one of yours, only GitHub's search says. A request to you by name doesn't need it: the
    /// search still has a pull request you've just reviewed.
    @Test func asksGitHubWhetherATeamIsYours() async throws {
        let github = GitHubStandIn { name, _ in
            if name == "YourPullRequests" {
                return PullRequestJSON.search(yours: [], waiting: [PullRequestJSON(number: 7, asked: ["?"]), PullRequestJSON(number: 9)])
            }
            return PullRequestJSON.list([PullRequestJSON(number: 9), PullRequestJSON(number: 8, asked: ["?"]), PullRequestJSON(number: 7, asked: ["?"])])
        }
        let list = try await github.client().pullRequests(of: "a/b")
        #expect(list.open.items.map(\.review) == [.noReviews, .waitingForReview, .waitingOnYou])
        #expect(list.beyond.isEmpty)
    }

    @Test func aFailedSearchLeavesTheList() async throws {
        let github = GitHubStandIn { name, _ in
            name == "YourPullRequests" ? GitHubStandIn.Answer(status: 502, body: "<html>")
                : PullRequestJSON.list([PullRequestJSON(number: 9)], total: 80, next: "x")
        }
        let list = try await github.client().pullRequests(of: "a/b")
        #expect(list.open.items.map(\.number) == [9] && list.beyond.isEmpty)
    }

    @Test func readsTheNextPage() async throws {
        let github = GitHubStandIn { name, variables in
            #expect(name == "PullRequestPage")
            let after = variables["after"] as? String
            let items = after == nil ? [PullRequestJSON(number: 5, state: "MERGED"), PullRequestJSON(number: 4, state: "CLOSED")]
                : [PullRequestJSON(number: 4, title: "moved", state: "CLOSED"), PullRequestJSON(number: 2, state: "CLOSED")]
            return GitHubStandIn.Answer(body: #"{"data": {\#(PullRequestJSON.viewer), "repository": {"pullRequests": "#
                + PullRequestJSON.connection(items, total: 3, next: after == nil ? "c1" : nil) + "}}}")
        }
        let first = try await github.client().pullRequestPage(of: "a/b", closed: true)
        #expect(first.items.map(\.state) == [.merged, .closed] && first.next == "c1")
        #expect(first.items.first?.ended != nil)
        let second = try await github.client().pullRequestPage(of: "a/b", closed: true, after: first.next)
        let both = first.appending(second)
        #expect(both.items.map(\.number) == [5, 4, 2] && both.items[1].title == "moved" && both.next == nil && both.total == 3)
    }

    @Test func bringsCommitsHereWithoutAnythingThatShows() async throws {
        let upstream = try await TestRepositories.make()
        defer { TestRepositories.remove(upstream) }
        try upstream.write("a\n", to: "a.txt")
        let base = try await upstream.commitAll("first")
        try upstream.write("b\n", to: "b.txt")
        let head = try await upstream.commitAll("the pull request")
        try await upstream.git(["update-ref", "refs/pull/15/head", head])
        try await upstream.git(["reset", "-q", "--hard", "HEAD~1"])
        try await upstream.git(["tag", "v1", head])

        let clone = try await TestRepositories.make()
        defer { TestRepositories.remove(clone) }
        let remote = upstream.root.path(percentEncoded: false)
        try await clone.addRemote("origin", url: remote)
        #expect(try await clone.missingCommits([head, base]) == [head, base])
        try await clone.fetchCommits([head, base], from: "origin", refs: ["refs/pull/15/head"])
        #expect(try await clone.missingCommits([head, base, String(repeating: "0", count: 40)]) == [String(repeating: "0", count: 40)])
        #expect(await clone.mergeBase(base, head) == base)
        #expect(try await clone.diffs(from: base, to: head).map(\.path) == ["b.txt"])
        // No branch, no tag, no FETCH_HEAD.
        #expect(try await clone.git(["for-each-ref"]).text.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: clone.root.appending(path: ".git/FETCH_HEAD").path(percentEncoded: false)))
        // An id nobody has: the refs are what's left to ask for, and they're here already.
        try await clone.fetchCommits([String(repeating: "1", count: 40)], from: "origin", refs: ["refs/pull/15/head"])
        await #expect(throws: GitError.self) { try await clone.fetchCommits([String(repeating: "1", count: 40)], from: "origin") }
        #expect(try await clone.missingCommits([]) == [])
    }

    /// Neither the commit a branch begins at nor the one before its last is in a clone that has only the last commit of each branch.
    @Test func readsWhatAShallowCloneMisses() async throws {
        let upstream = try await TestRepositories.make()
        defer { TestRepositories.remove(upstream) }
        var commits: [String] = []
        for name in ["a", "b", "c", "d"] {
            try upstream.write("\(name)\n", to: "\(name).txt")
            commits.append(try await upstream.commitAll(name))
        }
        // topic: c and d on b. main goes on from b as well.
        try await upstream.git(["branch", "topic"])
        try await upstream.git(["reset", "-q", "--hard", commits[1]])
        try upstream.write("e\n", to: "e.txt")
        let main = try await upstream.commitAll("e")

        let clone = try await TestRepositories.make()
        defer { TestRepositories.remove(clone) }
        try await clone.addRemote("origin", url: upstream.root.path(percentEncoded: false))
        try await clone.git(["fetch", "-q", "--depth=1", "origin"])
        #expect(clone.isShallow)
        #expect(await clone.mergeBase(main, commits[3]) == nil)
        #expect(await clone.resolve(commits[3] + "^1") == nil)
        #expect(try await clone.parent(of: commits[3]) == commits[2])
        #expect(try await clone.missingCommits([commits[1], commits[2]]) == [commits[1], commits[2]])
        try await clone.fetchCommitAlone(commits[1], from: "origin")
        #expect(try await clone.missingCommits([commits[0], commits[1]]) == [commits[0]])
        #expect(try await clone.diffs(from: commits[1], to: commits[3]).map(\.path) == ["c.txt", "d.txt"])

        // Another repository isn't a shallow one after it, and the first commit has none before it.
        let whole = try await TestRepositories.make()
        defer { TestRepositories.remove(whole) }
        try await whole.addRemote("origin", url: upstream.root.path(percentEncoded: false))
        try await whole.fetchCommitAlone(commits[1], from: "origin")
        #expect(!whole.isShallow)
        #expect(try await whole.parent(of: commits[1]) == commits[0])
        #expect(try await whole.parent(of: commits[0]) == nil)
    }

    @Test func checksOutAPullRequestFromAFork() async throws {
        let upstream = try await TestRepositories.make()
        defer { TestRepositories.remove(upstream) }
        try upstream.write("a\n", to: "a.txt")
        try await upstream.commitAll("first")
        try upstream.write("b\n", to: "b.txt")
        let head = try await upstream.commitAll("the pull request")
        // GitHub keeps every pull request's head at refs/pull/<n>/head.
        try await upstream.git(["update-ref", "refs/pull/15/head", head])
        try await upstream.git(["reset", "-q", "--hard", "HEAD~1"])

        let clone = try await TestRepositories.make()
        defer { TestRepositories.remove(clone) }
        try clone.write("mine\n", to: "mine.txt")
        try await clone.commitAll("mine")
        try await clone.addRemote("origin", url: upstream.root.path(percentEncoded: false))
        try await clone.fetchCommits([head], from: "origin", refs: ["refs/pull/15/head"])
        try await clone.createBranch("pr/15-b.c", startPoint: head, checkout: true)
        try await clone.follow(pullRequest: 15, of: "origin", on: "pr/15-b.c")
        #expect(await clone.branchFollowings() == ["pr/15-b.c": BranchFollowing(remote: "origin", ref: "refs/pull/15/head")])
        #expect(BranchFollowing(remote: "origin", ref: "refs/pull/15/head").pullRequest == 15)

        // The pull request got another commit: a plain `git pull` brings it.
        try await upstream.git(["switch", "-q", "--detach", head])
        try upstream.write("c\n", to: "c.txt")
        let next = try await upstream.commitAll("more")
        try await upstream.git(["update-ref", "refs/pull/15/head", next])
        try await clone.git(["pull", "--ff-only"])
        #expect(await clone.resolve("HEAD") == next)
    }

    @Test func knowsWhatBranchesFollow() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        #expect(await repository.branchFollowings().isEmpty)
        try repository.write("a\n", to: "a.txt")
        let first = try await repository.commitAll("first")
        for (key, value) in [("branch.feature/x.y.remote", "origin"), ("branch.feature/x.y.merge", "refs/heads/feature/x.y"), ("branch.fix.remote", "https://github.com/sungho-lee/powerlens.git"),
                             ("branch.fix.merge", "refs/heads/fix/markers"), ("branch.alone.remote", "origin"), ("branch.main.rebase", "true")] {
            try await repository.git(["config", key, value])
        }
        let followings = await repository.branchFollowings()
        #expect(Set(followings.keys) == ["feature/x.y", "fix"])
        #expect(followings["feature/x.y"]?.branch == "feature/x.y" && followings["feature/x.y"]?.pullRequest == nil)
        #expect(followings["fix"] == BranchFollowing(remote: "https://github.com/sungho-lee/powerlens.git", ref: "refs/heads/fix/markers"))

        // One branch of a remote, and no other.
        let clone = try await TestRepositories.make()
        defer { TestRepositories.remove(clone) }
        try await repository.git(["branch", "one"])
        try await repository.git(["branch", "two"])
        try await clone.addRemote("origin", url: repository.root.path(percentEncoded: false))
        try await clone.fetchBranch("one", from: "origin")
        #expect(try await clone.git(["for-each-ref", "--format=%(refname)"]).text == "refs/remotes/origin/one\n")
        try await clone.createBranch("one", startPoint: "origin/one", checkout: true)
        try repository.write("b\n", to: "b.txt")
        let second = try await repository.commitAll("second")
        try await repository.git(["branch", "-f", "one"])
        try await clone.fetchBranch("one", from: "origin")
        try await clone.fastForward(to: second)
        #expect(await clone.resolve("refs/heads/one") == second && first != second)
    }

    @Test func saysWhatWouldConflictAndLeavesTheFilesAlone() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        for name in ["Settings View.swift", "kept.txt", "설정.txt"] { try repository.write("1\n2\n3\n", to: name) }
        let base = try await repository.commitAll("first")
        for name in ["Settings View.swift", "kept.txt", "설정.txt"] { try repository.write("1\nours\n3\n", to: name) }
        let ours = try await repository.commitAll("ours")
        try await repository.git(["switch", "-q", "--detach", base])
        for name in ["Settings View.swift", "설정.txt"] { try repository.write("1\ntheirs\n3\n", to: name) }
        try repository.write("new\n", to: "new.txt")
        let theirs = try await repository.commitAll("theirs")
        try repository.write("not committed\n", to: "kept.txt")

        #expect(await repository.conflictingFiles(merging: theirs, into: ours) == ["Settings View.swift", "설정.txt"])
        #expect(await repository.conflictingFiles(merging: theirs, into: base) == [])
        #expect(await repository.conflictingFiles(merging: String(repeating: "1", count: 40), into: ours) == nil)
        #expect(try await repository.git(["status", "--porcelain"]).text == " M kept.txt\n")
        #expect(await repository.resolve("HEAD") == theirs)

        // What only a detached head has is in no branch and no tag.
        #expect(await !repository.isInRefs(theirs))
        #expect(await repository.isInRefs(base))
        #expect(await repository.isInRefs(ours))
        try await repository.git(["tag", "theirs", theirs])
        #expect(await repository.isInRefs(theirs))
        #expect(await !repository.isInRefs(String(repeating: "1", count: 40)))
    }

    @Test func findsThePullRequestsOfBranches() async throws {
        let github = GitHubStandIn { name, variables in
            #expect(name == "BranchPullRequests" && variables["b0"] as? String == "feature/x" && variables["b1"] as? String == "none" && variables["n0"] as? Int == 15)
            return .init(body: """
            {"data": {\(PullRequestJSON.viewer), "repository": {
              "b0": {"nodes": [\(PullRequestJSON(number: 9, state: "MERGED").text)]}, "b1": {"nodes": []}, "n0": \(PullRequestJSON(number: 15).text), "n1": null}},
             "errors": [{"type": "NOT_FOUND", "path": ["repository", "n1"], "message": "Could not resolve to a PullRequest with the number of 99."}]}
            """)
        }
        let branches = ["feature/x", "none"].map { GitHubClient.HeadBranch(repository: "progresshans/powerlens", name: $0, commit: "abc") }
        let found = try await github.client().pullRequests(of: "progresshans/powerlens", from: branches, numbers: [15, 99])
        #expect(found.map(\.number) == [9, 15] && found.map(\.state) == [.merged, .open])
        #expect(try await github.client().pullRequests(of: "progresshans/powerlens", from: []).isEmpty)
    }

    /// GitHub lists pull requests by a branch's name whatever fork it's in. When there are more of them than it was asked for, the
    /// one that's wanted is found by whose branch it is.
    @Test func findsThePullRequestOfABranchWithACommonName() async throws {
        let name = "patch-1+more", theirs = GitHubClient.HeadBranch(repository: "Sungho-Lee/powerlens", name: "patch-1+more", commit: "abc")
        @Sendable func row(_ number: Int, of owner: String) -> String {
            PullRequestJSON(number: number, state: "MERGED", fork: true).text.replacing("sungho-lee/powerlens", with: owner + "/powerlens").replacing("fix/shortfall-markers", with: "patch-1+more")
        }
        func one(_ number: Int, _ repository: String?, _ sha: String, merged: Bool = true, state: String = "closed") -> String {
            #"{"number": \#(number), "state": "\#(state)", "merged_at": \#(merged ? "\"2026-09-30T10:00:00Z\"" : "null"), "head": {"sha": "\#(sha)", "repo": \#(repository.map { "{\"full_name\": \"\($0)\"}" } ?? "null")}}"#
        }
        let looked = Sent()
        func github(cutOff: Bool, _ pages: [[String]]) -> GitHubStandIn {
            GitHubStandIn(requests: { request, called, variables in
                if called == "BranchPullRequests" {
                    if let number = variables["n0"] as? Int { return .init(body: #"{"data": {\#(PullRequestJSON.viewer), "repository": {"n0": \#(row(number, of: "sungho-lee"))}}}"#) }
                    #expect(variables["b0"] as? String == name)
                    return .init(body: #"{"data": {\#(PullRequestJSON.viewer), "repository": {"b0": {"pageInfo": {"hasNextPage": \#(cutOff)}, "nodes": [\#(row(9, of: "yuna-seo")), \#(row(8, of: "minji-park"))]}}}}"#)
                }
                looked.add(called + "?" + (request.url?.query(percentEncoded: true) ?? ""), [:])
                let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value.flatMap(Int.init) ?? 0
                return .init(body: "[" + pages[page - 1].joined(separator: ",") + "]")
            })
        }
        let others = (100 ..< 130).map { one($0, "sungho-lee/powerlens", "old") }
        // The second page has it: from this repository of theirs, merged with the commit that's here.
        let far = github(cutOff: true, [others, [one(7, "sungho-lee/other-lens", "abc"), one(6, "sungho-lee/powerlens", "abc", merged: false), one(5, "sungho-lee/powerlens", "abc")]])
        let found = try await far.client().pullRequests(of: "progresshans/powerlens", from: [theirs])
        #expect(found.map(\.number) == [9, 8, 5] && found.last?.isFrom("sungho-lee/PowerLens", home: "progresshans/powerlens") == true)
        let start = "GET repos/progresshans/powerlens/pulls?head=Sungho-Lee:patch-1%2Bmore&state=all&"
        #expect(looked.names.count == 2 && looked.names.allSatisfy { (path: String) -> Bool in path.hasPrefix(start) }, "\(looked.names)")
        // None of them is it, or there are no more than those two: nothing else is asked.
        let none = github(cutOff: true, [[others[0]]]), all = github(cutOff: false, [])
        #expect(try await none.client().pullRequests(of: "progresshans/powerlens", from: [theirs]).map(\.number) == [9, 8])
        #expect(try await all.client().pullRequests(of: "progresshans/powerlens", from: [theirs]).map(\.number) == [9, 8])
        #expect(looked.names.count == 3)
    }
}

@Suite("What GitHub's refusals mean", .hangGuard)
struct HostingProblemTests {
    private static func problem(_ answer: GitHubStandIn.Answer, token: String = "ghp_test") async -> HostingProblem? {
        let github = GitHubStandIn { _, _ in answer }
        do {
            _ = try await github.client(token: token).pullRequests(of: "progresshans/powerlens")
            return nil
        } catch {
            return error as? HostingProblem
        }
    }

    private static func refused(_ error: String, status: Int = 200, headers: [String: String] = [:]) -> GitHubStandIn.Answer {
        GitHubStandIn.Answer(status: status, headers: headers,
                             body: #"{"data": {\#(PullRequestJSON.viewer), "repository": null}, "errors": [\#(error)]}"#)
    }

    @Test func aTokenThatIsTurnedDown() async {
        let answer = GitHubStandIn.Answer(status: 401, body: #"{"message": "Bad credentials", "documentation_url": "https://docs.github.com/rest", "status": "401"}"#)
        #expect(await Self.problem(answer) == .signInTurnedDown)
    }

    @Test func aRepositoryTheAccountDoesntSee() async {
        let answer = Self.refused(#"{"type": "NOT_FOUND", "path": ["repository"], "locations": [{"line": 1, "column": 25}], "message": "Could not resolve to a Repository with the name 'progresshans/powerlens'."}"#)
        #expect(await Self.problem(answer) == .notFound)
        #expect(await Self.problem(GitHubStandIn.Answer(body: "{}")) == .unreadable)
        let github = GitHubStandIn { _, _ in answer }
        await #expect(throws: HostingProblem.notFound) { try await github.client().pullRequests(of: "powerlens") }
    }

    @Test func aTokenWithoutThePermission() async {
        let answer = Self.refused(#"{"type": "FORBIDDEN", "path": ["repository", "open"], "extensions": {"saml_failure": false}, "message": "Resource not accessible by personal access token"}"#)
        #expect(await Self.problem(answer, token: "github_pat_1") == .noPermission(fineGrained: true))
        #expect(await Self.problem(answer) == .noPermission(fineGrained: false))
        let scopes = GitHubStandIn.Answer(body: #"{"errors": [{"type": "INSUFFICIENT_SCOPES", "message": "Your token has not been granted the required scopes to execute this query."}]}"#)
        #expect(await Self.problem(scopes) == .noPermission(fineGrained: false))
    }

    @Test func whatAnOrganizationWants() async {
        let page = "https://github.com/orgs/acme/sso?authorization_request=AAAA"
        let saml = #"{"type": "FORBIDDEN", "path": ["repository"], "extensions": {"saml_failure": true}, "message": "Resource protected by organization SAML enforcement. You must grant your Personal Access token access to this organization."}"#
        #expect(await Self.problem(Self.refused(saml, headers: ["X-GitHub-SSO": "required; url=\(page)"])) == .singleSignOn(page: URL(string: page)))
        #expect(await Self.problem(Self.refused(saml)) == .singleSignOn(page: nil))
        let apps = #"{"type": "FORBIDDEN", "path": ["repository"], "message": "Although you appear to have the correct authorization credentials, the `acme` organization has enabled OAuth App access restrictions, meaning that data access to third-parties is limited."}"#
        #expect(await Self.problem(Self.refused(apps)) == .organizationApproval)
    }

    @Test func whenTheHoursRequestsAreUsedUp() async throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let used = GitHubStandIn.Answer(headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800000000"],
                                        body: #"{"errors": [{"type": "RATE_LIMITED", "message": "API rate limit exceeded for user ID 1."}]}"#)
        #expect(await Self.problem(used) == .limit(until: reset))
        // Too many at once: GitHub says how long, or a minute.
        let text = #"{"message": "You have exceeded a secondary rate limit. Please wait a few minutes before you try again."}"#
        for (headers, seconds) in [(["Retry-After": "120"], 120.0), ([:], 60.0)] {
            guard case .limit(let until?) = await Self.problem(GitHubStandIn.Answer(status: 403, headers: headers, body: text)) else {
                Issue.record("not a limit")
                continue
            }
            #expect(abs(until.timeIntervalSinceNow - seconds) < 30)
        }
    }

    @Test func noAnswerAndAnotherOnesPage() async {
        // A host nobody answers for.
        var client = GitHubStandIn { _, _ in GitHubStandIn.Answer(body: "") }.client()
        client.baseURL = URL(string: "https://nobody.test/api/v3")!
        await #expect(throws: HostingProblem.unreachable) { try await client.pullRequests(of: "a/b") }
        // A proxy's page, GitHub's when it's down.
        guard case .failed(let message) = await Self.problem(GitHubStandIn.Answer(status: 502, body: "<html>Bad gateway</html>")) else {
            Issue.record("not a failure")
            return
        }
        #expect(!message.isEmpty)
        #expect(await Self.problem(GitHubStandIn.Answer(body: "<html>Sign in to the Wi-Fi</html>")) == .unreadable)
    }

    @Test func asksTheRightAddress() {
        #expect(GitHubClient(baseURL: GitHubClient.apiURL(for: "github.com"), token: "").graphQLURL.absoluteString == "https://api.github.com/graphql")
        #expect(GitHubClient(baseURL: GitHubClient.apiURL(for: "git.example.com"), token: "").graphQLURL.absoluteString == "https://git.example.com/api/graphql")
    }
}

@Suite("The GitHub repository of the remotes", .hangGuard)
struct GitHubRepositoryNameTests {
    private static func name(_ address: String, servers: Set<String> = []) -> String? {
        RemoteURL(address).flatMap { GitHubRepositoryName($0, servers: servers) }.map { "\($0.host) \($0.fullName)" }
    }

    @Test func readsAddresses() {
        for address in ["https://github.com/progresshans/powerlens.git", "https://github.com/progresshans/powerlens", "https://someone@GitHub.com/progresshans/powerlens/",
                        "git@github.com:progresshans/powerlens.git", "ssh://git@ssh.github.com:443/progresshans/powerlens.git",
                        "git@github.com-work:progresshans/powerlens.git", "git@github-work:progresshans/powerlens.git",
                        "ssh://git@work.github.com/progresshans/powerlens.git", "https://www.github.com/progresshans/powerlens"] {
            #expect(Self.name(address) == "github.com progresshans/powerlens", "\(address)")
        }
        #expect(Self.name("git@github.example.com:tools/kit.git") == "github.example.com tools/kit")
        #expect(Self.name("git@github.company.com:tools/kit.git") == "github.company.com tools/kit")
        #expect(Self.name("git@code.example.com:tools/kit.git") == nil)
        #expect(Self.name("git@code.example.com:tools/kit.git", servers: ["code.example.com"]) == "code.example.com tools/kit")
        for address in ["https://gitlab.com/acme/recipe-box.git", "/Users/someone/powerlens.git", "https://github.com/powerlens", "https://github.com/a/b/c",
                        "https://github.com/../b"] {
            #expect(Self.name(address) == nil, "\(address)")
        }
    }

    @Test func aForksPullRequestsAreUpstream() {
        let fork = RemoteInfo(name: "origin", fetchURL: "git@github.com:someone/powerlens.git")
        let upstream = RemoteInfo(name: "upstream", fetchURL: "https://github.com/progresshans/powerlens.git")
        let again = RemoteInfo(name: "https", fetchURL: "https://github.com/ProgressHans/PowerLens")
        let mirror = RemoteInfo(name: "backup", fetchURL: "https://gitlab.com/progresshans/powerlens.git")
        #expect(GitHubRepositoryName.all(in: [mirror, fork, again, upstream]).map(\.fullName) == ["progresshans/powerlens", "someone/powerlens"])
        #expect(GitHubRepositoryName.all(in: [mirror]).isEmpty)
        #expect(GitHubRepositoryName(host: "github.com", owner: "a", name: "b").pullRequestsPage?.absoluteString == "https://github.com/a/b/pulls")
    }
}

@Suite("The lists kept on disk", .hangGuard)
struct PullRequestCacheTests {
    @Test func keepsAListPerAccountAndRepository() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kaern-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PullRequestCache(folder: folder)
        let github = GitHubStandIn { _, _ in PullRequestJSON.list([PullRequestJSON(number: 15, asked: ["progresshans"], reviews: ["a APPROVED"])]) }
        let list = try await github.client().pullRequests(of: "progresshans/powerlens")
        let powerlens = GitHubRepositoryName(host: "github.com", owner: "progresshans", name: "powerlens")
        let readAt = Date(timeIntervalSince1970: 1_790_000_000)
        #expect(cache.list(for: powerlens, login: "progresshans") == nil)
        cache.store(list, readAt: readAt, for: powerlens, login: "progresshans")
        cache.store(list, readAt: readAt, for: powerlens, login: "someone")

        let entry = try #require(cache.list(for: GitHubRepositoryName(host: "github.com", owner: "ProgressHans", name: "PowerLens"), login: "Progresshans"))
        #expect(entry.value == list && entry.readAt == readAt)
        let attributes = try FileManager.default.attributesOfItem(atPath: cache.file(for: powerlens, login: "someone").deletingLastPathComponent().path(percentEncoded: false))
        #expect((attributes[.posixPermissions] as? Int) == 0o700)

        // Signing out takes what that account could see, and nothing else.
        cache.keep(only: [(host: "github.com", login: "progresshans")])
        #expect(cache.list(for: powerlens, login: "someone") == nil)
        #expect(cache.list(for: powerlens, login: "progresshans") != nil)
        cache.remove(powerlens, login: "progresshans")
        #expect(cache.list(for: powerlens, login: "progresshans") == nil)
    }

    @Test func leavesFilesItDoesntKnow() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kaern-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PullRequestCache(folder: folder)
        let name = GitHubRepositoryName(host: "github.com", owner: "a", name: "b")
        let file = cache.file(for: name, login: "c")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version": 99, "readAt": "2026-09-29T08:20:00Z"}"#.utf8).write(to: file)
        #expect(cache.list(for: name, login: "c") == nil)
        // No name leads out of the folder.
        let odd = cache.file(for: GitHubRepositoryName(host: "..", owner: "../..", name: ".."), login: "/")
        #expect(odd.standardizedFileURL.path().hasPrefix(folder.standardizedFileURL.path()))
        #expect(!odd.path().contains("/../"))
    }

    @Test func keepsTheOnesThatWereOpened() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kaern-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PullRequestCache(folder: folder)
        let name = GitHubRepositoryName(host: "github.com", owner: "progresshans", name: "powerlens")
        let person = HostingPerson(login: "minji-park")
        func details(_ number: Int) -> PullRequestDetails {
            let pull = PullRequest(number: number, title: "One", page: URL(string: "https://github.com")!, state: .open, isDraft: false, created: .distantPast, updated: .distantPast,
                                   author: person, isYours: false, isFromFork: false, headBranch: "a", headCommit: "b", baseBranch: "c", reviewers: [], review: .noReviews, asksTeam: false)
            return PullRequestDetails(pull: pull, repository: "progresshans/powerlens", viewer: person,
                                      description: HostingComment(id: "PR", author: person, created: .distantPast, markdown: "", html: ""), baseCommit: "d")
        }
        #expect(cache.details(15, of: name, login: "a") == nil)
        cache.store(details(15), readAt: Date(timeIntervalSince1970: 1_790_000_000), for: name, login: "a")
        let entry = try #require(cache.details(15, of: name, login: "A"))
        #expect(entry.value.number == 15 && entry.readAt == Date(timeIntervalSince1970: 1_790_000_000))
        #expect(cache.details(15, of: name, login: "b") == nil)
        // Only so many: the ones opened longest ago go.
        for number in 100 ..< 100 + PullRequestCache.mostOpened {
            cache.store(details(number), readAt: .now, for: name, login: "a")
            let file = cache.openedFolder(for: name, login: "a").appending(path: "\(number).json")
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000_000_000 + Double(number))], ofItemAtPath: file.path(percentEncoded: false))
        }
        #expect(cache.opened(of: name, login: "a") == Set(100 ..< 100 + PullRequestCache.mostOpened))
        cache.remove(100, of: name, login: "a")
        #expect(cache.details(100, of: name, login: "a") == nil && cache.details(101, of: name, login: "a") != nil)
        // They go with the repository's list.
        cache.remove(name, login: "a")
        #expect(cache.opened(of: name, login: "a").isEmpty)
    }
}
