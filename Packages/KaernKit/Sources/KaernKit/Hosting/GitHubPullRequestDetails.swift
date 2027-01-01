import Foundation

// MARK: - Asking GitHub

extension GitHubClient {
    /// How much one request reads. A thread with its comments takes GitHub about 60 ms.
    private static let timelinePage = 100
    private static let threadPage = 40
    /// How many comments of a conversation come with it, and how many at a time after that.
    private static let commentPage = 50, moreComments = 100
    private static let filePage = 100

    /// A text and who wrote it. (Not for the pull request itself, which has no `viewerCanDelete`.) Naming the people behind
    /// reactions costs twenty times the points where they're four levels deep, so only the conversation's have them.
    static func textFields(namesReactions: Bool = true, isDeletable: Bool = true) -> String {
        """
        id url createdAt publishedAt lastEditedAt body bodyHTML viewerDidAuthor viewerCanUpdate \(isDeletable ? "viewerCanDelete isMinimized minimizedReason" : "")
        author { ...Person }
        reactionGroups { content viewerHasReacted \(namesReactions ? "reactors(first: 10) { totalCount nodes { ...Person } }" : "reactors { totalCount }") }
        """
    }

    static let threadFields = """
    fragment Thread on PullRequestReviewThread {
      id isResolved isOutdated path line startLine originalLine originalStartLine diffSide startDiffSide subjectType
      viewerCanReply viewerCanResolve viewerCanUnresolve
      resolvedBy { login name }
      start: comments(first: 1) { nodes { diffHunk pullRequestReview { id } originalCommit { oid } } }
      comments(first: \(commentPage)) { totalCount pageInfo { hasNextPage endCursor } nodes { state \(textFields(namesReactions: false)) } }
    }
    """

    private static let fileFields = "totalCount pageInfo { hasNextPage endCursor } nodes { path additions deletions changeType viewerViewedState }"

    private static let checkFields = """
    pageInfo { hasNextPage endCursor }
    nodes {
      __typename
      ... on CheckRun { name status conclusion startedAt completedAt permalink checkSuite { app { databaseId } workflowRun { databaseId event workflow { databaseId name } } } }
      ... on StatusContext { context state targetUrl description createdAt }
    }
    """

    private static let timelineFields = """
    pageInfo { hasNextPage endCursor }
    nodes {
      __typename
      ... on Node { id }
      ... on PullRequestCommit { commit { oid messageHeadline committedDate author { name user { login name } } } }
      ... on IssueComment { \(textFields()) }
      ... on PullRequestReview { \(textFields()) state submittedAt }
      ... on HeadRefForcePushedEvent { createdAt actor { ...Person } beforeCommit { oid } afterCommit { oid } }
      ... on ReviewRequestedEvent { createdAt actor { ...Person } requestedReviewer { __typename ...Person } }
      ... on ReviewRequestRemovedEvent { createdAt actor { ...Person } requestedReviewer { __typename ...Person } }
      ... on ReviewDismissedEvent { createdAt actor { ...Person } dismissalMessage review { author { ...Person } } }
      ... on MergedEvent { createdAt actor { ...Person } mergeRefName commit { oid } }
      ... on ClosedEvent { createdAt actor { ...Person } }
      ... on ReopenedEvent { createdAt actor { ...Person } }
      ... on ReadyForReviewEvent { createdAt actor { ...Person } }
      ... on ConvertToDraftEvent { createdAt actor { ...Person } }
      ... on RenamedTitleEvent { createdAt actor { ...Person } previousTitle currentTitle }
      ... on BaseRefChangedEvent { createdAt actor { ...Person } previousRefName currentRefName }
      ... on HeadRefDeletedEvent { createdAt actor { ...Person } }
      ... on HeadRefRestoredEvent { createdAt actor { ...Person } }
    }
    """

    /// The kinds of events that are read: the ones with a line in the conversation.
    private static let timelineKinds = """
    [PULL_REQUEST_COMMIT, ISSUE_COMMENT, PULL_REQUEST_REVIEW, HEAD_REF_FORCE_PUSHED_EVENT, REVIEW_REQUESTED_EVENT, REVIEW_REQUEST_REMOVED_EVENT,
     REVIEW_DISMISSED_EVENT, MERGED_EVENT, CLOSED_EVENT, REOPENED_EVENT, READY_FOR_REVIEW_EVENT, CONVERT_TO_DRAFT_EVENT, RENAMED_TITLE_EVENT,
     BASE_REF_CHANGED_EVENT, HEAD_REF_DELETED_EVENT, HEAD_REF_RESTORED_EVENT]
    """

    /// The commits a pull request goes from and to right now: a small question, for when a newer one would matter.
    public func pullRequestCommits(of repository: String, number: Int) async throws -> (base: String, head: String) {
        struct Reply: Decodable {
            struct Repository: Decodable { var pullRequest: PullRequest? }
            struct PullRequest: Decodable { var baseRefOid, headRefOid: String }
            var repository: Repository?
        }
        guard let (owner, name) = Self.split(repository) else { throw HostingProblem.notFound }
        let answer = try await graphQL("""
        query PullRequestCommits($owner: String!, $name: String!, $number: Int!) {
          repository(owner: $owner, name: $name) { pullRequest(number: $number) { baseRefOid headRefOid } }
        }
        """, variables: ["owner": owner, "name": name, "number": number], as: Reply.self)
        guard let pull = answer.data.repository?.pullRequest else { throw answer.problem }
        return (pull.baseRefOid, pull.headRefOid)
    }

    /// The last commit two commits have in common, which is what git calls their merge base: for a repository that doesn't have all
    /// of the history between them.
    public func mergeBase(of repository: String, _ base: String, _ head: String) async throws -> String {
        struct Reply: Decodable {
            struct Commit: Decodable { var sha: String }
            var merge_base_commit: Commit
        }
        // (Only the first page has the files that changed, with their diffs.)
        let data = try await request("GET", "repos/\(repository)/compare/\(base)...\(head)", query: [.init(name: "per_page", value: "1"), .init(name: "page", value: "2")])
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw HostingProblem.unreadable }
        return reply.merge_base_commit.sha
    }

    /// A pull request of `repository` ("owner/name") with its conversation, files and checks. Long ones have more to read
    /// after this (``PullRequestDetails/isPartial``).
    public func pullRequestDetails(of repository: String, number: Int) async throws -> PullRequestDetails {
        guard let (owner, name) = Self.split(repository) else { throw HostingProblem.notFound }
        let place: [String: any Sendable] = ["owner": owner, "name": name, "number": number]
        // Three questions at the same time: GitHub is done with them in the time the slowest takes, not all three.
        async let timeline = timeline(place, after: nil)
        async let threads = threads(place, after: nil)
        let answer = try await graphQL("""
        query PullRequestDetails($owner: String!, $name: String!, $number: Int!) {
          viewer { login name }
          repository(owner: $owner, name: $name) {
            nameWithOwner viewerPermission
            pullRequest(number: $number) {
              ...Row
              \(Self.textFields(isDeletable: false))
              viewerCanReact locked baseRefOid mergeable mergeStateStatus isInMergeQueue additions deletions changedFiles
              autoMergeRequest { enabledAt }
              headRef { name }
              mergeCommit { oid }
              mergedBy { ...Person }
              labels(first: 50) { nodes { name color description } }
              suggestedReviewers { isAuthor isCommenter reviewer { login name } }
              pending: reviews(states: PENDING, first: 1) { nodes { id body } }
              checks: statusCheckRollup { contexts(first: 100) { \(Self.checkFields) } }
              files(first: \(Self.filePage)) { \(Self.fileFields) }
            }
          }
        }
        \(Self.pullRequestFields)
        """, variables: place, as: DetailsData.self)
        guard let found = answer.data.repository, let pull = found.pullRequest else { throw answer.problem }
        // Checks can be unavailable independently. An unknown pending review, however, must not look like no review.
        if answer.errors.contains(where: { $0.path.contains("pending") }) { throw answer.problem }
        guard let reviews = pull.fields.pending?.nodes, !reviews.contains(where: { $0 == nil }) else { throw HostingProblem.unreadable }
        var details = pull.details(repository: found, viewer: answer.data.viewer.person, errors: answer.errors)
        let (events, moreEvents) = try await timeline
        details.timeline = TimelineEvent.joined(events)
        details.rest.timeline = moreEvents
        (details.threads, details.rest.threads) = try await threads
        try Task.checkCancellation()
        return details
    }

    /// `details` with the next stretch of everything there is more of.
    public func rest(of details: PullRequestDetails) async throws -> PullRequestDetails {
        guard let (owner, name) = Self.split(details.repository) else { throw HostingProblem.notFound }
        let place: [String: any Sendable] = ["owner": owner, "name": name, "number": details.number]
        let rest = details.rest
        async let timeline = rest.timeline == nil ? ([], nil) : timeline(place, after: rest.timeline)
        async let threads = rest.threads == nil ? ([], nil) : threads(place, after: rest.threads)
        async let comments = comments(ofLongOnesIn: details.threads)
        async let files = rest.files == nil ? ([], nil) : files(place, after: rest.files)
        async let checks = rest.checks == nil ? nil : checks(place, after: rest.checks)
        var details = details
        let (events, moreEvents) = try await timeline
        let known = Set(details.timeline.map(\.id))
        details.timeline = TimelineEvent.joined(details.timeline + events.filter { !known.contains($0.id) })
        details.rest.timeline = moreEvents
        for (id, page) in try await comments {
            guard let at = details.threads.firstIndex(where: { $0.id == id }) else { continue }
            var ids = Set(details.threads[at].comments.map(\.id))
            details.threads[at].comments += page.comments.filter { ids.insert($0.id).inserted }
            guard page.next != nil || details.threads[at].comments.count == details.threads[at].commentCount else {
                throw HostingProblem.unreadable
            }
            details.threads[at].next = page.next
        }
        let (threadPage, moreThreads) = try await threads
        details.threads += threadPage.filter { thread in !details.threads.contains { $0.id == thread.id } }
        details.rest.threads = moreThreads
        let (filePage, moreFiles) = try await files
        details.files += filePage.filter { file in !details.files.contains { $0.path == file.path } }
        details.rest.files = moreFiles
        if let next = try await checks { details.receive(next) }
        try Task.checkCancellation()
        return details
    }

    private func timeline(_ place: [String: any Sendable], after cursor: String?) async throws -> ([TimelineEvent], next: String?) {
        let answer = try await part("Timeline", """
        timelineItems(first: \(Self.timelinePage), after: $after, itemTypes: \(Self.timelineKinds)) { \(Self.timelineFields) }
        """, fragments: "fragment Person on Actor { login ... on User { name } }", place, after: cursor, as: TimelinePart.self)
        return (answer.timelineItems.nodes?.compactMap { $0?.event } ?? [], answer.timelineItems.pageInfo.next)
    }

    private func threads(_ place: [String: any Sendable], after cursor: String?) async throws -> ([ReviewThread], next: String?) {
        let answer = try await part("Threads", "reviewThreads(first: \(Self.threadPage), after: $after) { pageInfo { hasNextPage endCursor } nodes { ...Thread } }",
                                    fragments: "fragment Person on Actor { login ... on User { name } }\n" + Self.threadFields, place, after: cursor,
                                    requireComplete: true, as: ThreadsPart.self)
        let page = answer.reviewThreads
        let next = try page.pageInfo.cursor(after: cursor)
        guard next == nil || !page.nodes.isEmpty else { throw HostingProblem.unreadable }
        for thread in page.nodes {
            let more = try thread.comments.pageInfo.cursor(after: nil)
            guard more != nil || thread.comments.nodes.count == thread.comments.totalCount else { throw HostingProblem.unreadable }
        }
        return (page.nodes.map(\.thread), next)
    }

    /// Read up to ten conversations at a time. A missing alias or a failed field leaves the previous cursors intact.
    private func comments(ofLongOnesIn threads: [ReviewThread]) async throws -> [String: (comments: [HostingComment], next: String?)] {
        let long = threads.filter { $0.next != nil }.prefix(10)
        guard !long.isEmpty else { return [:] }
        var variables: [String: Any] = [:]
        for (index, thread) in long.enumerated() {
            variables["t\(index)"] = thread.id
            variables["a\(index)"] = thread.next
        }
        let names = long.indices.map { "$t\($0 - long.startIndex): ID!, $a\($0 - long.startIndex): String" }.joined(separator: ", ")
        let fields = long.indices.map {
            "t\($0 - long.startIndex): node(id: $t\($0 - long.startIndex)) { ... on PullRequestReviewThread { comments(first: \(Self.moreComments), after: $a\($0 - long.startIndex)) { pageInfo { hasNextPage endCursor } nodes { state \(Self.textFields(namesReactions: false)) } } } }"
        }
        let answer = try await graphQL("""
        query PullRequestComments(\(names)) {
          \(fields.joined(separator: "\n  "))
        }
        fragment Person on Actor { login ... on User { name } }
        """, variables: variables, as: [String: LongThread?].self)
        guard answer.errors.isEmpty else { throw answer.problem }
        var found: [String: (comments: [HostingComment], next: String?)] = [:]
        for (index, thread) in long.enumerated() {
            guard let page = answer.data["t\(index)"]??.comments else { throw HostingProblem.unreadable }
            let next = try page.pageInfo.cursor(after: thread.next)
            guard next == nil || !page.nodes.isEmpty else { throw HostingProblem.unreadable }
            found[thread.id] = (page.nodes.map(\.comment), next)
        }
        return found
    }

    private func files(_ place: [String: any Sendable], after cursor: String?) async throws -> ([PullRequestFile], next: String?) {
        let answer = try await part("Files", "files(first: \(Self.filePage), after: $after) { \(Self.fileFields) }", place, after: cursor, as: FilesPart.self)
        return (answer.files?.values.compactMap(\.file) ?? [], answer.files?.pageInfo?.next)
    }

    private func checks(_ place: [String: any Sendable], after cursor: String?) async throws -> CheckPage {
        let answer = try await wholePart("Checks", "checks: statusCheckRollup { contexts(first: 100, after: $after) { \(Self.checkFields) } }", place, after: cursor,
                                         as: ChecksPart.self)
        return CheckPage(answer.data.checks, errors: answer.errors, after: cursor)
    }

    /// One part of a pull request, from `cursor` on.
    private func part<T: Decodable>(_ name: String, _ fields: String, fragments: String = "", _ place: [String: any Sendable], after cursor: String?,
                                    requireComplete: Bool = false, as type: T.Type) async throws -> T {
        let answer = try await wholePart(name, fields, fragments: fragments, place, after: cursor, as: type)
        if requireComplete, !answer.errors.isEmpty { throw answer.problem }
        return answer.data
    }

    /// The same with what GitHub says is missing in it.
    private func wholePart<T: Decodable>(_ name: String, _ fields: String, fragments: String = "", _ place: [String: any Sendable], after cursor: String?,
                                         as type: T.Type) async throws -> GraphQLAnswer<T> {
        var variables = place
        if let cursor { variables["after"] = cursor }
        let answer = try await graphQL("""
        query PullRequest\(name)($owner: String!, $name: String!, $number: Int!, $after: String) {
          repository(owner: $owner, name: $name) { pullRequest(number: $number) { \(fields) } }
        }
        \(fragments)
        """, variables: variables, as: PartData<T>.self)
        guard let found = answer.data.repository?.pullRequest else { throw answer.problem }
        return GraphQLAnswer(data: found, errors: answer.errors, problem: answer.problem)
    }
}

// MARK: - GitHub's answers

struct GraphQLPageInfo: Decodable {
    var hasNextPage: Bool
    var endCursor: String?
    var next: String? { hasNextPage ? endCursor : nil }

    func cursor(after previous: String?) throws -> String? {
        guard hasNextPage else { return nil }
        guard let endCursor, !endCursor.isEmpty, endCursor != previous else { throw HostingProblem.unreadable }
        return endCursor
    }
}

private struct PartData<T: Decodable>: Decodable {
    struct Repository: Decodable { var pullRequest: T? }
    var repository: Repository?
}

/// One page of something.
private struct Page<T: Decodable>: Decodable {
    var totalCount: Int?
    var pageInfo: GraphQLPageInfo?
    var nodes: [T?]?
    var values: [T] { nodes?.compactMap(\.self) ?? [] }
}

private struct TimelinePart: Decodable {
    struct Items: Decodable {
        var pageInfo: GraphQLPageInfo
        var nodes: [EventData?]?
    }
    var timelineItems: Items
}

/// The absence of one review comment matters. Do not compact missing nodes or accept a missing pageInfo.
private struct ReviewPage<Node: Decodable>: Decodable {
    var pageInfo: GraphQLPageInfo
    var nodes: [Node]
}
private struct ThreadsPart: Decodable { var reviewThreads: ReviewPage<GraphQLThread> }
private struct LongThread: Decodable { var comments: ReviewPage<GraphQLText> }
private struct FilesPart: Decodable { var files: Page<FileData>? }
private struct ChecksPart: Decodable { var checks: CheckRollup? }
private struct CheckRollup: Decodable { var contexts: Page<CheckData>? }
private struct CommitName: Decodable { var oid: String }

/// GitHub can return the rest of the PR alongside a field error, missing nodes or a
/// broken cursor. Only a complete sequence can replace the independently read counts.
private enum CheckPage: Sendable {
    case unavailable
    case loaded([HostingCheck], next: String?)

    /// An absent rollup means "none" only when the independent list agrees.
    var confirmsEmpty: Bool {
        if case .loaded(let checks, nil) = self { return checks.isEmpty }
        return false
    }

    init(_ rollup: CheckRollup?, errors: [GraphQLError], after cursor: String? = nil) {
        guard !errors.missChecks else { self = .unavailable; return }
        guard let rollup else {
            self = cursor == nil ? .loaded([], next: nil) : .unavailable
            return
        }
        guard let nodes = rollup.contexts?.nodes, let info = rollup.contexts?.pageInfo else {
            self = .unavailable
            return
        }
        let checks = nodes.compactMap { $0?.check }
        guard checks.count == nodes.count, !checks.isEmpty || (!info.hasNextPage && cursor == nil) else {
            self = .unavailable
            return
        }
        do { self = .loaded(checks, next: try info.cursor(after: cursor)) }
        catch { self = .unavailable }
    }
}

private extension PullRequestDetails {
    mutating func receive(_ page: CheckPage) {
        switch page {
        case .unavailable:
            rest.checks = nil
            checks = nil
        case .loaded(let batch, let next):
            let all = HostingCheck.latest((checks ?? []) + batch)
            rest.checks = next
            // An absent list cannot contradict a nonempty rollup. A real rerun can,
            // once all the pages arrived and the newest result for each job is known.
            if all.isEmpty && pull.checks?.total != 0 {
                checks = nil
                return
            }
            checks = all
            if next == nil { pull.checks = ChecksSummary(all) }
        }
    }
}

/// The fields of `textFields`.
struct GraphQLText: Decodable {
    struct Reaction: Decodable {
        struct Reactors: Decodable {
            var totalCount: Int
            var nodes: [GraphQLPerson?]?
        }
        var content: String
        var viewerHasReacted: Bool
        var reactors: Reactors
    }

    var id: String
    var url: URL?
    var createdAt: Date
    /// Later than `createdAt` for a comment that waited in a review.
    var publishedAt: Date?
    var lastEditedAt: Date?
    var body: String?
    var bodyHTML: String?
    var viewerDidAuthor: Bool?
    var viewerCanUpdate: Bool?
    var viewerCanDelete: Bool?
    var isMinimized: Bool?
    var minimizedReason: String?
    var author: GraphQLPerson?
    var reactionGroups: [Reaction]?
    /// Of a comment on a line, or a review.
    var state: String?
    /// Of a review.
    var submittedAt: Date?

    var comment: HostingComment {
        HostingComment(
            id: id, page: url, author: author?.person ?? .ghost, isYours: viewerDidAuthor ?? false, created: submittedAt ?? publishedAt ?? createdAt, edited: lastEditedAt,
            markdown: body ?? "", html: bodyHTML ?? "", canEdit: viewerCanUpdate ?? false, canDelete: viewerCanDelete ?? false,
            reactions: reactions, isPending: state == "PENDING", hiddenAs: isMinimized == true ? minimizedReason?.lowercased() ?? "hidden" : nil)
    }

    var reactions: [HostingReaction] { Self.reactions(reactionGroups) }

    static func reactions(_ groups: [Reaction]?) -> [HostingReaction] {
        (groups ?? []).compactMap { group in
            guard let kind = HostingReaction.Kind(rawValue: group.content), group.reactors.totalCount > 0 else { return nil }
            return HostingReaction(kind: kind, count: group.reactors.totalCount, isYours: group.viewerHasReacted,
                                   people: (group.reactors.nodes ?? []).compactMap { $0?.person })
        }
    }
}

/// The fragment `Thread`.
struct GraphQLThread: Decodable {
    struct Start: Decodable {
        struct Review: Decodable { var id: String }
        struct Commit: Decodable { var oid: String }
        var diffHunk: String?
        var pullRequestReview: Review?
        var originalCommit: Commit?
    }
    struct Comments: Decodable {
        var totalCount: Int
        var pageInfo: GraphQLPageInfo
        var nodes: [GraphQLText]
    }

    var id: String
    var isResolved: Bool
    var isOutdated: Bool
    var path: String
    var line: Int?
    var startLine: Int?
    var originalLine: Int?
    var originalStartLine: Int?
    var diffSide: String
    var subjectType: String
    var viewerCanReply: Bool
    var viewerCanResolve: Bool
    var viewerCanUnresolve: Bool
    var resolvedBy: GraphQLPerson?
    var start: GraphQLNodes<Start>
    var comments: Comments

    var thread: ReviewThread {
        let first = start.values.first
        var thread = ReviewThread(
            id: id, path: path, isOnFile: subjectType == "FILE", side: ReviewThread.Side(rawValue: diffSide) ?? .new, line: line, firstLine: startLine,
            originalLine: originalLine, originalFirstLine: originalStartLine, originalCommit: first?.originalCommit?.oid, isOutdated: isOutdated,
            isResolved: isResolved, resolvedBy: resolvedBy?.person, canReply: viewerCanReply, canResolve: viewerCanResolve, canReopen: viewerCanUnresolve,
            review: first?.pullRequestReview?.id, hunk: first?.diffHunk ?? "", comments: comments.nodes.map(\.comment),
            commentCount: comments.totalCount)
        thread.next = comments.pageInfo.next
        return thread
    }
}

struct FileData: Decodable {
    var path: String
    var additions: Int
    var deletions: Int
    var changeType: String
    var viewerViewedState: String

    var file: PullRequestFile {
        PullRequestFile(path: path, additions: additions, deletions: deletions, kind: .init(rawValue: changeType) ?? .modified,
                        viewed: .init(rawValue: viewerViewedState) ?? .no)
    }
}

private struct CheckData: Decodable {
    struct Suite: Decodable {
        struct App: Decodable { var databaseId: Int? }
        struct Run: Decodable {
            struct Workflow: Decodable {
                var databaseId: Int?
                var name: String
            }
            var databaseId: Int?
            var event: String?
            var workflow: Workflow?
        }
        var app: App?
        var workflowRun: Run?
    }

    var kind: String
    // A job of GitHub Actions, or a check of an app.
    var name: String?
    var status: String?
    var conclusion: String?
    var startedAt: Date?
    var completedAt: Date?
    var permalink: URL?
    var checkSuite: Suite?
    // What another service says about the commit.
    var context: String?
    var state: String?
    var targetUrl: URL?
    var description: String?
    var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case kind = "__typename", name, status, conclusion, startedAt, completedAt, permalink, checkSuite, context, state, targetUrl, description, createdAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(String.self, forKey: .kind)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        conclusion = try container.decodeIfPresent(String.self, forKey: .conclusion)
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt)
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        // An address a service wrote may be none.
        permalink = try? container.decodeIfPresent(URL.self, forKey: .permalink)
        checkSuite = try container.decodeIfPresent(Suite.self, forKey: .checkSuite)
        context = try container.decodeIfPresent(String.self, forKey: .context)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        targetUrl = try? container.decodeIfPresent(URL.self, forKey: .targetUrl)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
    }

    var check: HostingCheck? {
        if kind == "StatusContext" {
            guard let context else { return nil }
            let outcome: HostingCheck.Outcome = switch state {
            case "SUCCESS": .passed
            case "FAILURE", "ERROR": .failed
            case "EXPECTED": .waiting
            default: .running
            }
            return HostingCheck(name: context, outcome: outcome, note: description.flatMap { $0.isEmpty ? nil : $0 }, started: createdAt, page: targetUrl, source: "status")
        }
        guard let name else { return nil }
        let (outcome, note): (HostingCheck.Outcome, String?) = switch (status, conclusion) {
        case ("COMPLETED", "SUCCESS"): (.passed, nil)
        case ("COMPLETED", "NEUTRAL"), ("COMPLETED", "SKIPPED"), ("COMPLETED", "STALE"): (.skipped, conclusion == "SKIPPED" ? "Skipped" : nil)
        case ("COMPLETED", "TIMED_OUT"): (.failed, "Timed out")
        case ("COMPLETED", "CANCELLED"): (.failed, "Cancelled")
        case ("COMPLETED", "ACTION_REQUIRED"): (.failed, "Action required")
        case ("COMPLETED", "STARTUP_FAILURE"): (.failed, "Couldn’t start")
        case ("COMPLETED", _): (.failed, nil)
        case ("IN_PROGRESS", _): (.running, nil)
        case ("WAITING", _): (.waiting, "Waiting for approval")
        default: (.waiting, nil)
        }
        let run = checkSuite?.workflowRun
        // (Two workflows can have the same name, and two apps a check with the same.)
        let source = run.map { "\($0.workflow?.databaseId ?? 0) \($0.event ?? "")" } ?? checkSuite?.app?.databaseId.map { "app \($0)" }
        return HostingCheck(name: name, workflow: run?.workflow?.name, outcome: outcome, note: note, started: startedAt, finished: completedAt, page: permalink,
                            run: run?.databaseId, source: source)
    }
}

private struct EventData: Decodable {
    struct Commit: Decodable {
        struct Author: Decodable {
            var name: String?
            var user: GraphQLPerson?
        }
        var oid: String
        var messageHeadline: String?
        var committedDate: Date?
        var author: Author?
    }
    struct Reviewer: Decodable {
        var login: String?
        var name: String?
    }
    struct Review: Decodable { var author: GraphQLPerson? }

    var kind: String
    var id: String
    /// A comment or a review.
    var text: GraphQLText?
    var state: String?
    var createdAt: Date?
    var actor: GraphQLPerson?
    var commit: Commit?
    var beforeCommit: CommitName?
    var afterCommit: CommitName?
    var requestedReviewer: Reviewer?
    var dismissalMessage: String?
    var review: Review?
    var mergeRefName: String?
    var previousTitle: String?
    var currentTitle: String?
    var previousRefName: String?
    var currentRefName: String?

    enum CodingKeys: String, CodingKey {
        case kind = "__typename", id, state, createdAt, actor, commit, beforeCommit, afterCommit, requestedReviewer, dismissalMessage, review, mergeRefName,
             previousTitle, currentTitle, previousRefName, currentRefName
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(String.self, forKey: .kind)
        id = try container.decode(String.self, forKey: .id)
        if kind == "IssueComment" || kind == "PullRequestReview" {
            text = try GraphQLText(from: decoder)
            state = try container.decodeIfPresent(String.self, forKey: .state)
            return
        }
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        actor = try container.decodeIfPresent(GraphQLPerson.self, forKey: .actor)
        commit = try container.decodeIfPresent(Commit.self, forKey: .commit)
        beforeCommit = try container.decodeIfPresent(CommitName.self, forKey: .beforeCommit)
        afterCommit = try container.decodeIfPresent(CommitName.self, forKey: .afterCommit)
        requestedReviewer = try container.decodeIfPresent(Reviewer.self, forKey: .requestedReviewer)
        dismissalMessage = try container.decodeIfPresent(String.self, forKey: .dismissalMessage)
        review = try container.decodeIfPresent(Review.self, forKey: .review)
        mergeRefName = try container.decodeIfPresent(String.self, forKey: .mergeRefName)
        previousTitle = try container.decodeIfPresent(String.self, forKey: .previousTitle)
        currentTitle = try container.decodeIfPresent(String.self, forKey: .currentTitle)
        previousRefName = try container.decodeIfPresent(String.self, forKey: .previousRefName)
        currentRefName = try container.decodeIfPresent(String.self, forKey: .currentRefName)
    }

    /// `nil`: not one of the conversation's (a review that isn't submitted, a kind GitHub added since).
    var event: TimelineEvent? {
        if let text {
            let comment = text.comment
            guard kind == "PullRequestReview" else { return TimelineEvent(id: id, date: comment.created, actor: comment.author, kind: .comment(comment)) }
            let verdict: TimelineEvent.Verdict
            switch state {
            case "PENDING": return nil
            case "APPROVED": verdict = .approved
            case "CHANGES_REQUESTED": verdict = .changesRequested
            case "DISMISSED": verdict = .dismissed
            default: verdict = .commented
            }
            return TimelineEvent(id: id, date: comment.created, actor: comment.author, kind: .review(comment, verdict))
        }
        let actor = actor?.person ?? .ghost
        let reviewer = requestedReviewer?.login.map { HostingPerson(login: $0, name: requestedReviewer?.name) }
        let what: TimelineEvent.Kind
        switch kind {
        case "PullRequestCommit":
            guard let commit else { return nil }
            let name = commit.author?.name ?? ""
            let author = commit.author?.user?.person ?? HostingPerson(login: name.isEmpty ? "unknown" : name)
            let date = commit.committedDate ?? .distantPast
            return TimelineEvent(id: id, date: date, actor: author,
                                 kind: .commits([HostingCommit(id: commit.oid, summary: commit.messageHeadline ?? "", author: author, date: date)]))
        case "HeadRefForcePushedEvent": what = .forcePushed(from: beforeCommit?.oid, to: afterCommit?.oid)
        case "ReviewRequestedEvent": what = .askedForReview(reviewer.map { [$0] } ?? [], teams: reviewer == nil ? 1 : 0)
        case "ReviewRequestRemovedEvent": what = .tookBackRequest(reviewer.map { [$0] } ?? [], teams: reviewer == nil ? 1 : 0)
        case "ReviewDismissedEvent": what = .dismissedReview(of: review?.author?.person, message: dismissalMessage.flatMap { $0.isEmpty ? nil : $0 })
        case "MergedEvent": what = .merged(commit: commit?.oid, into: mergeRefName ?? "")
        case "ClosedEvent": what = .closed
        case "ReopenedEvent": what = .reopened
        case "ReadyForReviewEvent": what = .markedReady
        case "ConvertToDraftEvent": what = .madeDraft
        case "RenamedTitleEvent": what = .renamed(from: previousTitle ?? "", to: currentTitle ?? "")
        case "BaseRefChangedEvent": what = .changedBase(from: previousRefName ?? "", to: currentRefName ?? "")
        case "HeadRefDeletedEvent": what = .deletedBranch
        case "HeadRefRestoredEvent": what = .restoredBranch
        default: return nil
        }
        return TimelineEvent(id: id, date: createdAt ?? .distantPast, actor: actor, kind: what)
    }
}

private struct DetailsData: Decodable {
    struct Repository: Decodable {
        var nameWithOwner: String
        var viewerPermission: String?
        var pullRequest: Pull?
    }

    struct Pull: Decodable {
        struct Label: Decodable {
            var name: String
            var color: String
            var description: String?
        }
        struct Suggested: Decodable {
            var isAuthor: Bool
            var isCommenter: Bool
            var reviewer: GraphQLPerson
        }
        struct Pending: Decodable {
            var id: String
            var body: String?
        }
        struct Name: Decodable { var name: String }
        struct AutoMerge: Decodable { var enabledAt: Date? }
        struct Fields: Decodable {
            var viewerCanReact: Bool
            var locked: Bool
            var baseRefOid: String
            var mergeable: String
            var mergeStateStatus: String
            var isInMergeQueue: Bool
            var additions: Int
            var deletions: Int
            var changedFiles: Int
            var autoMergeRequest: AutoMerge?
            var headRef: Name?
            var mergeCommit: CommitName?
            var mergedBy: GraphQLPerson?
            var labels: GraphQLNodes<Label>?
            var suggestedReviewers: [Suggested?]?
            var pending: GraphQLNodes<Pending>?
            var checks: CheckRollup?
            var files: Page<FileData>?
        }

        var row: GraphQLPullRequest
        var text: GraphQLText
        var fields: Fields

        init(from decoder: any Decoder) throws {
            row = try GraphQLPullRequest(from: decoder)
            text = try GraphQLText(from: decoder)
            fields = try Fields(from: decoder)
        }

        func details(repository: Repository, viewer: HostingPerson, errors: [GraphQLError]) -> PullRequestDetails {
            let checks = CheckPage(fields.checks, errors: errors)
            let pull = row.pullRequest(viewer: viewer, absentRollupIsEmpty: checks.confirmsEmpty)
            let access: PullRequestDetails.Access = switch repository.viewerPermission {
            case "ADMIN", "MAINTAIN", "WRITE": .write
            case "TRIAGE", "MODERATE", "TRIAGE_PLUS": .triage
            default: .read
            }
            let merging: PullRequestDetails.Merging = switch (fields.mergeable, fields.mergeStateStatus) {
            case ("CONFLICTING", _), (_, "DIRTY"): .conflicts
            case ("UNKNOWN", _), (_, "UNKNOWN"): .unknown
            case (_, "BLOCKED"): .blocked
            case (_, "BEHIND"): .behind
            default: .clean
            }
            let files = fields.files?.values.map(\.file) ?? []
            var details = PullRequestDetails(
                pull: pull, repository: repository.nameWithOwner, viewer: viewer, access: access, description: text.comment, canReact: fields.viewerCanReact,
                isLocked: fields.locked, baseCommit: fields.baseRefOid, hasHeadBranch: fields.headRef != nil,
                merging: merging, mergesItself: fields.isInMergeQueue || fields.autoMergeRequest != nil, mergeCommit: fields.mergeCommit?.oid,
                mergedBy: fields.mergedBy?.person, additions: fields.additions, deletions: fields.deletions, fileCount: fields.changedFiles,
                labels: (fields.labels?.values ?? []).map { .init(name: $0.name, color: $0.color, about: $0.description.flatMap { $0.isEmpty ? nil : $0 }) },
                checks: nil, files: files,
                suggestions: (fields.suggestedReviewers ?? []).compactMap(\.self).map { .init(person: $0.reviewer.person, isAuthor: $0.isAuthor, isCommenter: $0.isCommenter) },
                pendingReview: fields.pending?.values.first.map { .init(id: $0.id, text: $0.body ?? "") })
            details.rest.files = fields.files?.pageInfo?.next
            details.receive(checks)
            return details
        }
    }

    var viewer: GraphQLPerson
    var repository: Repository?
}
