import Foundation

// MARK: - What is sent

/// A comment on lines of a pull request's changes, or on a file, that begins a conversation.
public struct NewReviewThread: Sendable, Hashable, Codable {
    public var path: String
    /// `nil`: about the file.
    public var line: Int?
    /// The first line, when there are several.
    public var firstLine: Int?
    public var side: ReviewThread.Side
    public var text: String

    public init(path: String, line: Int?, firstLine: Int? = nil, side: ReviewThread.Side = .new, text: String) {
        self.path = path
        self.line = line
        self.firstLine = firstLine
        self.side = side
        self.text = text
    }

    fileprivate var input: [String: Any] {
        var input: [String: Any] = ["path": path, "body": text]
        guard let line else { return input }
        input["line"] = line
        input["side"] = side.rawValue
        if let firstLine, firstLine < line {
            input["startLine"] = firstLine
            input["startSide"] = side.rawValue
        }
        return input
    }
}

/// What a review says.
public enum ReviewDecision: String, Sendable, Hashable, Codable, CaseIterable {
    case comment = "COMMENT", approve = "APPROVE", requestChanges = "REQUEST_CHANGES"
}

/// Where a text of a pull request is, which decides how it's changed.
public enum HostingCommentPlace: Sendable, Hashable {
    /// The text under the title.
    case description
    /// A comment in the conversation.
    case conversation
    /// The words of a review.
    case review
    /// A comment on lines or on a file.
    case thread
}

// MARK: - Sending it

/// What Kaern changes on a pull request. `pullRequest` is the identifier of ``PullRequestDetails/description``.
/// Mutations throw ``HostingProblem``. A ``ReviewCheckFailure`` means the corresponding write was never attempted.
extension GitHubClient {
    private static let person = "fragment Person on Actor { login ... on User { name } }"
    private static var text: String { textFields() }

    /// Adds a comment at the end of the conversation.
    public func addComment(_ text: String, to pullRequest: String) async throws -> TimelineEvent {
        struct Payload: Decodable {
            struct Edge: Decodable { var node: GraphQLText }
            var commentEdge: Edge
        }
        let sent = try await change("addComment", ["subjectId": pullRequest, "body": text], "commentEdge { node { \(Self.text) } }", as: Payload.self)
        let comment = sent.commentEdge.node.comment
        return TimelineEvent(id: comment.id, date: comment.created, actor: comment.author, kind: .comment(comment))
    }

    /// Answers in a conversation. `review`: the one you haven't submitted; the answer goes out with it.
    public func reply(_ text: String, in thread: String, review: String? = nil) async throws -> HostingComment {
        struct Payload: Decodable { var comment: GraphQLText }
        var input: [String: Any] = ["pullRequestReviewThreadId": thread, "body": text]
        if let review { input["pullRequestReviewId"] = review }
        return try await change("addPullRequestReviewThreadReply", input, "comment { state \(Self.text) }", as: Payload.self).comment.comment
    }

    /// Marks a conversation as resolved, or opens it again.
    public func setResolved(_ isResolved: Bool, thread: String) async throws -> ReviewThread.Resolution {
        struct Payload: Decodable {
            struct Thread: Decodable {
                var isResolved, viewerCanResolve, viewerCanUnresolve: Bool
                var resolvedBy: GraphQLPerson?
            }
            var thread: Thread
        }
        let result = try await change(isResolved ? "resolveReviewThread" : "unresolveReviewThread", ["threadId": thread],
                                      "thread { isResolved resolvedBy { login name } viewerCanResolve viewerCanUnresolve }", as: Payload.self).thread
        return .init(isResolved: result.isResolved, resolvedBy: result.resolvedBy?.person,
                     canResolve: result.viewerCanResolve, canReopen: result.viewerCanUnresolve)
    }

    // MARK: Texts that are there

    public func edit(_ place: HostingCommentPlace, _ id: String, to text: String) async throws -> HostingComment {
        struct Payload: Decodable { var text: GraphQLText }
        let (field, name, answer): (String, String, String) = switch place {
        case .description: ("updatePullRequest", "pullRequestId", "text: pullRequest { \(Self.textFields(isDeletable: false)) }")
        case .conversation: ("updateIssueComment", "id", "text: issueComment { \(Self.text) }")
        case .review: ("updatePullRequestReview", "pullRequestReviewId", "text: pullRequestReview { state submittedAt \(Self.text) }")
        case .thread: ("updatePullRequestReviewComment", "pullRequestReviewCommentId", "text: pullRequestReviewComment { state \(Self.text) }")
        }
        return try await change(field, [name: id, "body": text], answer, as: Payload.self).text.comment
    }

    /// Deletes a comment. (A description and the words of a sent review can't be deleted.)
    public func delete(_ place: HostingCommentPlace, _ id: String) async throws {
        let field = place == .thread ? "deletePullRequestReviewComment" : "deleteIssueComment"
        _ = try await change(field, ["id": id], "clientMutationId", as: Nothing.self)
    }

    /// Leaves a reaction or takes yours back; the ones that are there then.
    public func react(_ kind: HostingReaction.Kind, on isOn: Bool, to id: String) async throws -> [HostingReaction] {
        struct Payload: Decodable {
            struct Subject: Decodable { var reactionGroups: [GraphQLText.Reaction]? }
            var subject: Subject?
        }
        let sent = try await change(isOn ? "addReaction" : "removeReaction", ["subjectId": id, "content": kind.rawValue],
                                    "subject { reactionGroups { content viewerHasReacted reactors(first: 10) { totalCount nodes { ...Person } } } }", as: Payload.self)
        return GraphQLText.reactions(sent.subject?.reactionGroups)
    }

    // MARK: Reviews

    /// Sends a comment on lines right away (`isPending` false), or begins a review with it, as it's written about `commit`. It
    /// fails when a review is begun already: that one's comments are never sent along by this.
    public func beginThread(_ thread: NewReviewThread, on pullRequest: String, commit: String, isPending: Bool) async throws {
        guard thread.line != nil else {
            // A comment on a file only goes into a review that is there.
            let review = try await beginReview(on: pullRequest, commit: commit)
            var comments: [String: String] = [:]
            func expected() -> PullRequestDetails.ReviewSnapshot {
                .init(pullRequest: pullRequest, head: commit, pending: .init(id: review), comments: comments)
            }
            do {
                let added = try await addThread(thread, to: review)
                guard !isPending else { return }
                guard let comment = added.comments.first else { throw HostingProblem.unreadable }
                comments[comment.id] = thread.text
                _ = try await submitReview(expected(), .comment, text: "")
            } catch let failure as ReviewCheckFailure {
                // In particular, don't discard a review someone just added to.
                throw failure
            } catch {
                // Clean up only if the temporary review still holds exactly what we put there.
                try? await discardReview(expected())
                throw error
            }
            return
        }
        var input: [String: Any] = ["pullRequestId": pullRequest, "commitOID": commit, "threads": [thread.input]]
        if !isPending { input["event"] = ReviewDecision.comment.rawValue }
        _ = try await change("addPullRequestReview", input, "pullRequestReview { id }", as: ReviewPayload.self)
    }

    private struct ReviewPayload: Decodable {
        struct Review: Decodable { var id: String }
        var pullRequestReview: Review
    }

    private func beginReview(on pullRequest: String, commit: String) async throws -> String {
        try await change("addPullRequestReview", ["pullRequestId": pullRequest, "commitOID": commit], "pullRequestReview { id }", as: ReviewPayload.self).pullRequestReview.id
    }

    /// Adds a comment to the review you haven't submitted. GitHub counts its lines in the pull request's last commit, whatever the
    /// review was begun on (``pullRequestCommits(of:number:)`` says which that is).
    public func addThread(_ thread: NewReviewThread, to review: String) async throws -> ReviewThread {
        struct Payload: Decodable { var thread: GraphQLThread? }
        var input = thread.input
        input["pullRequestReviewId"] = review
        if thread.line == nil { input["subjectType"] = "FILE" }
        let begun = try await change("addPullRequestReviewThread", input, "thread { ...Thread }", fragments: Self.threadFields, as: Payload.self).thread
        // (For lines that aren't in its diff it may answer with nothing, and no error.)
        guard let begun else { throw HostingProblem.failed("GitHub didn’t take it. Its lines may not be in the changes anymore.") }
        return begun.thread
    }

    /// Submits what was shown, with a new summary. A failed check never issues the mutation.
    public func submitReview(_ displayed: PullRequestDetails.ReviewSnapshot, _ decision: ReviewDecision, text: String) async throws -> TimelineEvent {
        try await verifyPendingReview(displayed)
        let review = displayed.pending
        struct Payload: Decodable { var pullRequestReview: GraphQLText }
        var input: [String: Any] = ["event": decision.rawValue]
        // (Words the review has on GitHub go out with it unless it's told that there are none.)
        if !text.isEmpty || review?.text.isEmpty == false { input["body"] = text }
        let sent: Payload
        if let review {
            input["pullRequestReviewId"] = review.id
            sent = try await change("submitPullRequestReview", input, "pullRequestReview { state submittedAt \(Self.text) }", as: Payload.self)
        } else {
            input["pullRequestId"] = displayed.pullRequest
            input["commitOID"] = displayed.head
            sent = try await change("addPullRequestReview", input, "pullRequestReview { state submittedAt \(Self.text) }", as: Payload.self)
        }
        let words = sent.pullRequestReview.comment
        let verdict: TimelineEvent.Verdict = switch decision {
        case .approve: .approved
        case .requestChanges: .changesRequested
        case .comment: .commented
        }
        return TimelineEvent(id: words.id, date: words.created, actor: words.author, kind: .review(words, verdict))
    }

    /// Throws away the review you haven't submitted, with its comments.
    public func discardReview(_ displayed: PullRequestDetails.ReviewSnapshot) async throws {
        guard let review = displayed.pending else { throw ReviewCheckFailure(problem: .notFound) }
        try await verifyPendingReview(displayed)
        _ = try await change("deletePullRequestReview", ["pullRequestReviewId": review.id], "clientMutationId", as: Nothing.self)
    }

    // MARK: The rest of the page

    /// Marks files as viewed by you, or not: the ones GitHub did, and what was in the way of the others.
    public func setViewed(_ isViewed: Bool, _ paths: [String], in pullRequest: String) async throws -> (done: [String], problem: HostingProblem?) {
        let field = isViewed ? "markFileAsViewed" : "unmarkFileAsViewed", type = isViewed ? "MarkFileAsViewedInput" : "UnmarkFileAsViewedInput"
        // One request changes many: GitHub works through its fields one after another.
        var done: [String] = [], rest = paths[...]
        while !rest.isEmpty {
            let some = rest.prefix(25)
            rest = rest.dropFirst(25)
            let names = some.indices.map { "$i\($0): \(type)!" }.joined(separator: ", ")
            let fields = some.indices.map { "f\($0): \(field)(input: $i\($0)) { clientMutationId }" }.joined(separator: "\n")
            let inputs = Dictionary(uniqueKeysWithValues: some.indices.map { ("i\($0)", ["pullRequestId": pullRequest, "path": paths[$0]]) })
            do {
                let answer = try await graphQL("mutation \(isViewed ? "MarkFilesAsViewed" : "UnmarkFilesAsViewed")(\(names)) {\n\(fields)\n}", variables: inputs, as: [String: Nothing?].self)
                // (The ones it couldn't do are `null`.)
                done += answer.errors.isEmpty ? Array(some) : some.indices.filter { (answer.data["f\($0)"] ?? nil) != nil }.map { paths[$0] }
                if !answer.errors.isEmpty { return (done, answer.problem) }
            } catch let problem as HostingProblem {
                return (done, problem)
            }
        }
        return (done, nil)
    }

    /// A draft becomes ready for review.
    public func markReady(_ pullRequest: String) async throws {
        _ = try await change("markPullRequestReadyForReview", ["pullRequestId": pullRequest], "clientMutationId", as: Nothing.self)
    }

    /// Asks people for a review (again), by their logins.
    public func askForReview(_ logins: [String], number: Int, in repository: String) async throws {
        try await request("POST", "repos/\(repository)/pulls/\(number)/requested_reviewers", body: ["reviewers": logins])
    }

    public func takeBackRequest(to login: String, number: Int, in repository: String) async throws {
        try await request("DELETE", "repos/\(repository)/pulls/\(number)/requested_reviewers", body: ["reviewers": [login]])
    }

    /// Runs the failed jobs of a workflow run again, and the ones that wait for them.
    public func rerunFailedJobs(run: Int, in repository: String) async throws {
        try await request("POST", "repos/\(repository)/actions/runs/\(run)/rerun-failed-jobs")
    }

    /// The people who can be asked for a review: who has access to the repository, at most a hundred, or the ones `matching` a
    /// name or a login.
    public func reviewers(in repository: String, matching text: String = "") async throws -> [HostingPerson] {
        struct Answer: Decodable {
            struct Repository: Decodable { var assignableUsers: GraphQLNodes<GraphQLPerson> }
            var repository: Repository?
        }
        guard let (owner, name) = Self.split(repository) else { throw HostingProblem.notFound }
        var variables: [String: Any] = ["owner": owner, "name": name]
        if !text.isEmpty { variables["text"] = text }
        let answer = try await graphQL("""
        query ReviewersToAsk($owner: String!, $name: String!, $text: String) {
          repository(owner: $owner, name: $name) { assignableUsers(first: 100, query: $text) { nodes { login name } } }
        }
        """, variables: variables, as: Answer.self)
        guard let found = answer.data.repository else { throw answer.problem }
        return found.assignableUsers.values.map(\.person)
    }

    // MARK: Requests

    private struct Nothing: Decodable {
        init(from decoder: any Decoder) throws {}
    }

    private struct Change<Payload: Decodable>: Decodable { var done: Payload? }

    /// One change: `field` of GitHub's `Mutation` with its input, and the fields that come back.
    private func change<Payload: Decodable>(_ field: String, _ input: [String: Any], _ fields: String, fragments: String = "",
                                            as type: Payload.Type) async throws -> Payload {
        let name = field.prefix(1).uppercased() + field.dropFirst()
        let people = fields.contains("...Person") || fragments.contains("...Person") ? Self.person : ""
        let answer = try await graphQL("""
        mutation \(name)($input: \(name)Input!) { done: \(field)(input: $input) { \(fields) } }
        \(people)
        \(fragments)
        """, variables: ["input": input], as: Change<Payload>.self)
        guard let done = answer.data.done else { throw answer.problem }
        return done
    }

    /// What only the REST API has.
    @discardableResult
    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> Data {
        var url = baseURL.appending(path: path)
        // ("+" stands for a space there, unless it's written as a number. A branch may have one in its name.)
        if !query.isEmpty { url = URL(string: url.appending(queryItems: query).absoluteString.replacing("+", with: "%2B")) ?? url }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Kaern", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await self.data(for: request)
        } catch is URLError {
            throw HostingProblem.unreachable
        }
        let http = response as? HTTPURLResponse, status = http?.statusCode ?? 0
        guard !(200 ..< 300).contains(status) else { return data }
        var headers: [String: String] = [:]
        for (name, value) in http?.allHeaderFields ?? [:] {
            if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
        }
        struct Said: Decodable { var message: String? }
        let said = (try? JSONDecoder().decode(Said.self, from: data))?.message ?? ""
        throw HostingProblem.from(status: status, headers: headers, errors: [], message: said, token: token)
    }
}

// MARK: - Showing it at once

/// What a change makes of the page before it's read again.
extension PullRequestDetails {
    public mutating func add(_ event: TimelineEvent) {
        guard !timeline.contains(where: { $0.id == event.id }) else { return }
        timeline = TimelineEvent.joined(timeline + [event])
    }

    /// The comment with its identifier, wherever it is.
    public mutating func update(_ id: String, _ change: (inout HostingComment) -> Void) {
        if description.id == id {
            change(&description)
            return
        }
        for at in timeline.indices {
            switch timeline[at].kind {
            case .comment(var comment) where comment.id == id:
                change(&comment)
                timeline[at].kind = .comment(comment)
                return
            case .review(var comment, let verdict) where comment.id == id:
                change(&comment)
                timeline[at].kind = .review(comment, verdict)
                return
            default: continue
            }
        }
        for at in threads.indices {
            guard let inside = threads[at].comments.firstIndex(where: { $0.id == id }) else { continue }
            change(&threads[at].comments[inside])
            return
        }
    }

    public mutating func remove(_ id: String) {
        timeline.removeAll { if case .comment(let comment) = $0.kind { comment.id == id } else { false } }
        for at in threads.indices {
            guard threads[at].comments.contains(where: { $0.id == id }) else { continue }
            threads[at].comments.removeAll { $0.id == id }
            threads[at].commentCount -= 1
        }
        // A conversation goes with its last comment.
        threads.removeAll { $0.comments.isEmpty }
    }

    public mutating func add(_ comment: HostingComment, to thread: String) {
        guard let at = threads.firstIndex(where: { $0.id == thread }), !threads[at].comments.contains(where: { $0.id == comment.id }) else { return }
        threads[at].comments.append(comment)
        threads[at].commentCount += 1
    }

    public mutating func add(_ thread: ReviewThread) {
        if !threads.contains(where: { $0.id == thread.id }) { threads.append(thread) }
    }

    public mutating func setResolution(_ resolution: ReviewThread.Resolution, thread: String) {
        guard let at = threads.firstIndex(where: { $0.id == thread }) else { return }
        threads[at].resolution = resolution
    }

    public mutating func setResolved(_ isResolved: Bool, thread: String) {
        setResolution(.init(isResolved: isResolved, resolvedBy: isResolved ? viewer : nil, canResolve: !isResolved, canReopen: isResolved), thread: thread)
    }

    /// The review went out: its comments are everyone's now, and you have reviewed.
    public mutating func submitted(_ event: TimelineEvent, _ decision: ReviewDecision) {
        for at in threads.indices {
            for inside in threads[at].comments.indices { threads[at].comments[inside].isPending = false }
        }
        pendingReview = nil
        add(event)
        guard !pull.isYours else { return }
        let verdict: PullRequest.Reviewer.Verdict = switch decision {
        case .comment: .commented
        case .approve: .approved
        case .requestChanges: .changesRequested
        }
        if let at = pull.reviewers.firstIndex(where: { $0.person.login == viewer.login }) {
            // A comment leaves an approval or a request for changes you gave before.
            if verdict != .commented || pull.reviewers[at].verdict == .requested { pull.reviewers[at].verdict = verdict }
        } else {
            pull.reviewers.append(.init(person: viewer, verdict: verdict))
        }
        if pull.reviewers.contains(where: { $0.verdict == .changesRequested }) {
            pull.review = .changesRequested
        } else if verdict == .approved {
            pull.review = .approved
        } else if pull.review == .waitingOnYou {
            pull.review = pull.reviewers.contains { $0.verdict == .approved } ? .approved : pull.reviewers.contains { $0.verdict == .requested } ? .waitingForReview : .commented
        }
    }

    public mutating func setViewed(_ isViewed: Bool, _ paths: Set<String>) {
        for at in files.indices where paths.contains(files[at].path) { files[at].viewed = isViewed ? .yes : .no }
    }

    public mutating func asked(_ person: HostingPerson) {
        pull.reviewers.removeAll { $0.person.login == person.login }
        pull.reviewers.insert(.init(person: person, verdict: .requested), at: 0)
        suggestions.removeAll { $0.person.login == person.login }
        if pull.review == .noReviews || pull.review == .commented { pull.review = .waitingForReview }
    }

    public mutating func tookBackRequest(to person: HostingPerson) {
        pull.reviewers.removeAll { $0.person.login == person.login && $0.verdict == .requested }
        if pull.reviewers.isEmpty, !pull.asksTeam, pull.review == .waitingForReview { pull.review = .noReviews }
    }

    /// Asking someone, or taking that back, didn't get through: this person is where they were `before`. Others may have been asked
    /// since, and stay.
    public mutating func putBack(_ person: HostingPerson, from before: PullRequestDetails) {
        func isThem(_ other: HostingPerson) -> Bool { other.login == person.login }
        pull.reviewers.removeAll { isThem($0.person) }
        if let at = before.pull.reviewers.firstIndex(where: { isThem($0.person) }) {
            pull.reviewers.insert(before.pull.reviewers[at], at: min(at, pull.reviewers.count))
        }
        if let at = before.suggestions.firstIndex(where: { isThem($0.person) }), !suggestions.contains(where: { isThem($0.person) }) {
            suggestions.insert(before.suggestions[at], at: min(at, suggestions.count))
        }
        if pull.asksSomeone {
            if pull.review == .noReviews || pull.review == .commented { pull.review = .waitingForReview }
        } else if pull.review == .waitingForReview, before.pull.review != .waitingForReview || before.pull.asksSomeone {
            // (Nobody was asked and it waited all the same: the branch's rules want a review.)
            pull.review = pull.reviewers.contains { $0.verdict == .commented } ? .commented : .noReviews
        }
    }
}
