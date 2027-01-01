import Foundation

// MARK: - What people write

/// Something written on GitHub: a pull request's description, a comment, the words of a review.
public struct HostingComment: Sendable, Hashable, Codable, Identifiable {
    /// GitHub's identifier, which a change or an answer names it with.
    public var id: String
    public var page: URL?
    public var author: HostingPerson
    public var isYours: Bool
    public var created: Date
    /// When it was changed last, if it was.
    public var edited: Date?
    /// As it was typed, to edit and to quote.
    public var markdown: String
    /// As GitHub shows it (``RichText``).
    public var html: String
    public var canEdit: Bool
    public var canDelete: Bool
    public var reactions: [HostingReaction]
    /// Belongs to a review you haven't submitted: only you see it.
    public var isPending: Bool
    /// Why it's hidden on GitHub ("outdated", "spam", "resolved"…): it shows folded there.
    public var hiddenAs: String?

    public init(id: String, page: URL? = nil, author: HostingPerson, isYours: Bool = false, created: Date, edited: Date? = nil, markdown: String,
                html: String, canEdit: Bool = false, canDelete: Bool = false, reactions: [HostingReaction] = [], isPending: Bool = false,
                hiddenAs: String? = nil) {
        self.id = id
        self.page = page
        self.author = author
        self.isYours = isYours
        self.created = created
        self.edited = edited
        self.markdown = markdown
        self.html = html
        self.canEdit = canEdit
        self.canDelete = canDelete
        self.reactions = reactions
        self.isPending = isPending
        self.hiddenAs = hiddenAs
    }

    public var isEmpty: Bool { html.isEmpty && markdown.allSatisfy(\.isWhitespace) }
}

/// One kind of reaction to something, and how many people left it.
public struct HostingReaction: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case thumbsUp = "THUMBS_UP", thumbsDown = "THUMBS_DOWN", laugh = "LAUGH", hooray = "HOORAY", confused = "CONFUSED", heart = "HEART",
             rocket = "ROCKET", eyes = "EYES"

        public var emoji: String {
            switch self {
            case .thumbsUp: "👍"
            case .thumbsDown: "👎"
            case .laugh: "😄"
            case .hooray: "🎉"
            case .confused: "😕"
            case .heart: "❤️"
            case .rocket: "🚀"
            case .eyes: "👀"
            }
        }
    }

    public var kind: Kind
    public var count: Int
    public var isYours: Bool
    /// Some of the people, where GitHub was asked for them.
    public var people: [HostingPerson]

    public init(kind: Kind, count: Int, isYours: Bool = false, people: [HostingPerson] = []) {
        self.kind = kind
        self.count = count
        self.isYours = isYours
        self.people = people
    }

    public var id: Kind { kind }
}

// MARK: - The conversation

/// A commit of a pull request.
public struct HostingCommit: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    /// The first line of its message.
    public var summary: String
    /// Someone GitHub doesn't know has the name from the commit for a login.
    public var author: HostingPerson
    public var date: Date

    public init(id: String, summary: String, author: HostingPerson, date: Date) {
        self.id = id
        self.summary = summary
        self.author = author
        self.date = date
    }
}

/// One thing that happened to a pull request.
public struct TimelineEvent: Sendable, Hashable, Codable, Identifiable {
    public enum Verdict: String, Sendable, Hashable, Codable {
        case commented, approved, changesRequested
        /// An approval or a request for changes that doesn't count anymore.
        case dismissed
    }

    public enum Kind: Sendable, Hashable, Codable {
        case comment(HostingComment)
        case review(HostingComment, Verdict)
        case commits([HostingCommit])
        case forcePushed(from: String?, to: String?)
        /// `teams`: how many asked for that have no name here (a team, or someone the token can't see).
        case askedForReview([HostingPerson], teams: Int)
        case tookBackRequest([HostingPerson], teams: Int)
        /// `of`: whose review it was.
        case dismissedReview(of: HostingPerson?, message: String?)
        case merged(commit: String?, into: String)
        case closed, reopened, markedReady, madeDraft
        case renamed(from: String, to: String)
        case changedBase(from: String, to: String)
        case deletedBranch, restoredBranch
    }

    public var id: String
    public var date: Date
    public var actor: HostingPerson
    public var kind: Kind

    public init(id: String, date: Date, actor: HostingPerson, kind: Kind) {
        self.id = id
        self.date = date
        self.actor = actor
        self.kind = kind
    }

    /// Neighbors that are one thing: commits by the same person, reviews asked for in one go, and the closing that comes with
    /// a merge. (Done again after another page is added, it joins what the pages split.)
    static func joined(_ events: [TimelineEvent]) -> [TimelineEvent] {
        var result: [TimelineEvent] = []
        for event in events {
            if event.kind == .closed, case .merged? = result.last?.kind { continue }
            if case .merged = event.kind, result.last?.kind == .closed { result.removeLast() }
            guard let last = result.last, last.actor.login == event.actor.login else {
                result.append(event)
                continue
            }
            switch (last.kind, event.kind) {
            case (.commits(let before), .commits(let more)):
                result[result.count - 1].kind = .commits(before + more)
                result[result.count - 1].date = event.date
            case (.askedForReview(let before, let teams), .askedForReview(let more, let others)) where event.date.timeIntervalSince(last.date) < 60:
                result[result.count - 1].kind = .askedForReview(before + more.filter { !before.contains($0) }, teams: teams + others)
            case (.tookBackRequest(let before, let teams), .tookBackRequest(let more, let others)) where event.date.timeIntervalSince(last.date) < 60:
                result[result.count - 1].kind = .tookBackRequest(before + more.filter { !before.contains($0) }, teams: teams + others)
            default:
                result.append(event)
            }
        }
        return result
    }
}

/// A conversation on a line, on several, or on a whole file.
public struct ReviewThread: Sendable, Hashable, Codable, Identifiable {
    /// The version of the file its lines are counted in.
    public enum Side: String, Sendable, Hashable, Codable {
        case old = "LEFT", new = "RIGHT"
    }

    /// These are the only fields a resolve, reopen or rollback owns.
    public struct Resolution: Sendable, Hashable {
        public let isResolved: Bool
        public let resolvedBy: HostingPerson?
        public let canResolve: Bool
        public let canReopen: Bool
    }

    public var resolution: Resolution {
        get { Resolution(isResolved: isResolved, resolvedBy: resolvedBy, canResolve: canResolve, canReopen: canReopen) }
        set {
            isResolved = newValue.isResolved
            resolvedBy = newValue.resolvedBy
            canResolve = newValue.canResolve
            canReopen = newValue.canReopen
        }
    }

    public var id: String
    public var path: String
    /// About the file, not a line of it.
    public var isOnFile: Bool
    public var side: Side
    /// The last line it's about; `nil` once the lines changed so much that they aren't in the changes anymore.
    public var line: Int?
    /// The first one, when there are several.
    public var firstLine: Int?
    /// The lines in the version it was written about.
    public var originalLine: Int?
    public var originalFirstLine: Int?
    public var originalCommit: String?
    /// The lines changed since.
    public var isOutdated: Bool
    public var isResolved: Bool
    public var resolvedBy: HostingPerson?
    public var canReply: Bool
    public var canResolve: Bool
    public var canReopen: Bool
    /// The review it was begun in.
    public var review: String?
    /// The piece of the diff it's about, ending at its last line, as GitHub keeps it.
    public var hunk: String
    public var comments: [HostingComment]
    /// How many there are on GitHub.
    public var commentCount: Int
    /// Where they go on, when not all of them came with it.
    var next: String?

    public init(id: String, path: String, isOnFile: Bool = false, side: Side = .new, line: Int? = nil, firstLine: Int? = nil, originalLine: Int? = nil,
                originalFirstLine: Int? = nil, originalCommit: String? = nil, isOutdated: Bool = false, isResolved: Bool = false,
                resolvedBy: HostingPerson? = nil, canReply: Bool = false, canResolve: Bool = false, canReopen: Bool = false, review: String? = nil,
                hunk: String = "", comments: [HostingComment], commentCount: Int? = nil) {
        self.id = id
        self.path = path
        self.isOnFile = isOnFile
        self.side = side
        self.line = line
        self.firstLine = firstLine
        self.originalLine = originalLine
        self.originalFirstLine = originalFirstLine
        self.originalCommit = originalCommit
        self.isOutdated = isOutdated
        self.isResolved = isResolved
        self.resolvedBy = resolvedBy
        self.canReply = canReply
        self.canResolve = canResolve
        self.canReopen = canReopen
        self.review = review
        self.hunk = hunk
        self.comments = comments
        self.commentCount = commentCount ?? comments.count
    }

    /// Part of a review you haven't submitted.
    public var isPending: Bool { comments.first?.isPending ?? false }

    /// The end of the piece of the diff it's about, for reading it without the file: the lines it names (`most` at most), or
    /// the last `usual`. `nil`: it's about a file, or GitHub has no diff for it.
    public func excerpt(usual: Int = 4, most: Int = 8) -> DiffHunk? {
        guard !isOnFile, hunk.hasPrefix("@@"),
              var piece = DiffParser.parse(Data("diff --git a/a b/a\n--- a/a\n+++ b/a\n\(hunk)\n".utf8)).first?.hunks.first else { return nil }
        let lines = piece.lines.filter { $0.kind != .noNewline }
        let named = if let last = originalLine, let first = originalFirstLine, first < last { last - first + 1 } else { 0 }
        piece.lines = lines.suffix(named > usual ? min(named, most) : usual).enumerated().map { index, line in
            var line = line
            line.id = index
            return line
        }
        return piece.lines.isEmpty ? nil : piece
    }
}

/// An event as the conversation shows it, with the threads its review began.
public struct ConversationItem: Sendable, Hashable, Identifiable {
    public var event: TimelineEvent
    public var threads: [ReviewThread]

    public var id: String { event.id }
}

// MARK: - Files and checks

/// A file a pull request changes.
public struct PullRequestFile: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case added = "ADDED", deleted = "DELETED", modified = "MODIFIED", renamed = "RENAMED", copied = "COPIED"
        /// Its mode, not what's in it.
        case changed = "CHANGED"
    }

    public enum Viewed: String, Sendable, Hashable, Codable {
        case no = "UNVIEWED", yes = "VIEWED"
        /// It was viewed, and changed since.
        case changedSince = "DISMISSED"
    }

    public var path: String
    public var additions: Int
    public var deletions: Int
    public var kind: Kind
    public var viewed: Viewed

    public init(path: String, additions: Int, deletions: Int, kind: Kind = .modified, viewed: Viewed = .no) {
        self.path = path
        self.additions = additions
        self.deletions = deletions
        self.kind = kind
        self.viewed = viewed
    }

    public var id: String { path }
}

/// One check of a pull request's last commit.
public struct HostingCheck: Sendable, Hashable, Codable, Identifiable {
    public enum Outcome: String, Sendable, Hashable, Codable {
        case passed, failed, running
        /// Not begun yet.
        case waiting
        case skipped
    }

    public var name: String
    /// The workflow it's a job of.
    public var workflow: String?
    public var outcome: Outcome
    /// More than the outcome says: "Timed out", "Cancelled", what another service wrote.
    public var note: String?
    public var started: Date?
    public var finished: Date?
    /// Its log.
    public var page: URL?
    /// The run of the workflow, to run its failed jobs again.
    public var run: Int?
    /// Who reports it, to tell two with the same name apart: a workflow and the event that started it, an app, or a commit status.
    /// Each counts beside the others.
    var source: String?

    public init(name: String, workflow: String? = nil, outcome: Outcome, note: String? = nil, started: Date? = nil, finished: Date? = nil,
                page: URL? = nil, run: Int? = nil, source: String? = nil) {
        self.name = name
        self.workflow = workflow
        self.outcome = outcome
        self.note = note
        self.started = started
        self.finished = finished
        self.page = page
        self.run = run
        self.source = source
    }

    public var id: String { [workflow ?? "", source ?? "", name].joined(separator: "\n") }

    /// A workflow that ran again for the same commit has its earlier checks in GitHub's answer as well: only the last one
    /// of each counts.
    static func latest(_ checks: [HostingCheck]) -> [HostingCheck] {
        var places: [String: Int] = [:]
        var result: [HostingCheck] = []
        for check in checks {
            if let at = places[check.id] {
                if check.began >= result[at].began { result[at] = check }
            } else {
                places[check.id] = result.count
                result.append(check)
            }
        }
        return result
    }

    /// When it began, to tell which of two came later. One that waits may not say, and is the later one.
    private var began: Date { started ?? (outcome == .waiting || outcome == .running ? .distantFuture : finished ?? .distantPast) }
}

extension ChecksSummary {
    public init(_ checks: [HostingCheck]) {
        self.init(passed: checks.count { $0.outcome == .passed }, failed: checks.count { $0.outcome == .failed },
                  pending: checks.count { $0.outcome == .running || $0.outcome == .waiting })
    }
}

// MARK: - All of it

/// What a pull request's page shows.
public struct PullRequestDetails: Sendable, Hashable, Codable {
    public struct Label: Sendable, Hashable, Codable, Identifiable {
        public var name: String
        /// "d73a4a".
        public var color: String
        public var about: String?
        public var id: String { name }

        public init(name: String, color: String, about: String? = nil) {
            self.name = name
            self.color = color
            self.about = about
        }
    }

    /// Whether it can go into its base branch.
    public enum Merging: String, Sendable, Hashable, Codable {
        /// GitHub works it out after every change, and is asked again a little later.
        case unknown
        case clean
        case conflicts
        /// The base branch's rules aren't met yet.
        case blocked
        /// They want the base branch's last commits in it first.
        case behind
    }

    /// What you may do in the repository.
    public enum Access: String, Sendable, Hashable, Codable, Comparable {
        case read, triage, write

        public static func < (one: Access, other: Access) -> Bool {
            let order: [Access] = [.read, .triage, .write]
            return order.firstIndex(of: one)! < order.firstIndex(of: other)!
        }
    }

    public struct Suggestion: Sendable, Hashable, Codable, Identifiable {
        public var person: HostingPerson
        /// Wrote some of the lines that change.
        public var isAuthor: Bool
        /// Reviewed those files before.
        public var isCommenter: Bool
        public var id: String { person.login }

        public init(person: HostingPerson, isAuthor: Bool = false, isCommenter: Bool = false) {
            self.person = person
            self.isAuthor = isAuthor
            self.isCommenter = isCommenter
        }
    }

    /// A review you began and haven't submitted. Its comments are the pending ``threads``.
    public struct PendingReview: Sendable, Hashable, Codable {
        public var id: String
        public var text: String

        public init(id: String, text: String = "") {
            self.id = id
            self.text = text
        }
    }

    /// Where the parts go on that didn't fit in the first answer.
    struct Rest: Sendable, Hashable, Codable {
        var timeline: String?
        var threads: String?
        var files: String?
        var checks: String?

        var isEmpty: Bool { timeline == nil && threads == nil && files == nil && checks == nil }
    }

    /// What the list shows of it.
    public var pull: PullRequest
    /// "owner/name" as GitHub writes it.
    public var repository: String
    public var viewer: HostingPerson
    public var access: Access
    /// The text under the title. Its `id` is the pull request's.
    public var description: HostingComment
    public var canReact: Bool
    /// Only people who can write to the repository may comment.
    public var isLocked: Bool
    /// The base branch's commit the changes are measured from (with ``PullRequest/headCommit``, by their merge base).
    public var baseCommit: String
    /// The branch with the changes is still there.
    public var hasHeadBranch: Bool
    public var merging: Merging
    /// It goes in by itself: it waits in the merge queue, or auto-merge is on.
    public var mergesItself: Bool
    public var mergeCommit: String?
    public var mergedBy: HostingPerson?
    public var additions: Int
    public var deletions: Int
    /// How many files it changes (``files`` may still miss some).
    public var fileCount: Int
    public var labels: [Label]
    /// The loaded portion of the checks. Absent when GitHub couldn't supply a reliable list.
    public var checks: [HostingCheck]?
    /// An incomplete page cannot determine the state of a run, including whether to offer a rerun.
    public var completeChecks: [HostingCheck]? { rest.checks == nil ? checks : nil }
    public var files: [PullRequestFile]
    public var suggestions: [Suggestion]
    public var pendingReview: PendingReview?
    public var timeline: [TimelineEvent]
    public var threads: [ReviewThread]
    var rest: Rest

    public init(pull: PullRequest, repository: String, viewer: HostingPerson, access: Access = .read, description: HostingComment, canReact: Bool = true,
                isLocked: Bool = false, baseCommit: String, hasHeadBranch: Bool = true, merging: Merging = .clean,
                mergesItself: Bool = false, mergeCommit: String? = nil, mergedBy: HostingPerson? = nil, additions: Int = 0, deletions: Int = 0,
                fileCount: Int = 0, labels: [Label] = [], checks: [HostingCheck]? = [], files: [PullRequestFile] = [], suggestions: [Suggestion] = [],
                pendingReview: PendingReview? = nil, timeline: [TimelineEvent] = [], threads: [ReviewThread] = []) {
        self.pull = pull
        self.repository = repository
        self.viewer = viewer
        self.access = access
        self.description = description
        self.canReact = canReact
        self.isLocked = isLocked
        self.baseCommit = baseCommit
        self.hasHeadBranch = hasHeadBranch
        self.merging = merging
        self.mergesItself = mergesItself
        self.mergeCommit = mergeCommit
        self.mergedBy = mergedBy
        self.additions = additions
        self.deletions = deletions
        self.fileCount = fileCount
        self.labels = labels
        self.checks = checks
        self.files = files
        self.suggestions = suggestions
        self.pendingReview = pendingReview
        self.timeline = timeline
        self.threads = threads
        rest = Rest()
    }

    public var number: Int { pull.number }
    /// Something is still to be read (``GitHubClient/rest(of:)``): a long conversation, hundreds of files.
    public var isPartial: Bool { !rest.isEmpty || threads.contains { $0.next != nil } }
    /// More of the conversation is still to be read.
    public var hasMoreConversation: Bool { rest.timeline != nil || rest.threads != nil }

    /// Every comment of the review you haven't submitted is here. (While a long conversation is read, some may still come: one of
    /// its threads, or an answer far down in one.)
    public var isReviewComplete: Bool {
        guard pendingReview != nil else { return !threads.contains { $0.comments.contains(where: \.isPending) } }
        return rest.threads == nil && threads.allSatisfy { $0.next == nil && $0.commentCount == $0.comments.count }
    }

    /// Its commits, the first one first.
    public var commits: [HostingCommit] {
        timeline.flatMap { event -> [HostingCommit] in if case .commits(let commits) = event.kind { commits } else { [] } }
    }

    /// Everyone's threads, without the ones of the review you haven't submitted.
    public var sharedThreads: [ReviewThread] { threads.filter { !$0.isPending } }
    /// The ones that go out with your review.
    public var pendingThreads: [ReviewThread] { threads.filter(\.isPending) }

    /// Every text there is, with its identifier.
    public var comments: [HostingComment] {
        let spoken = timeline.compactMap { event -> HostingComment? in
            switch event.kind {
            case .comment(let comment), .review(let comment, _): comment
            default: nil
            }
        }
        return [description] + spoken + threads.flatMap(\.comments)
    }

    /// The conversation: what happened, in its order, with the threads under the reviews that began them. A review without
    /// words that began none (it holds only an answer in someone else's thread) isn't in it: the answer is in its thread.
    public var conversation: [ConversationItem] {
        var byReview: [String: [ReviewThread]] = [:]
        var alone: [ReviewThread] = []
        let reviews = Set(timeline.compactMap { event in if case .review(let comment, _) = event.kind { comment.id } else { nil } })
        for thread in sharedThreads {
            if let review = thread.review, reviews.contains(review) { byReview[review, default: []].append(thread) } else { alone.append(thread) }
        }
        var items: [ConversationItem] = []
        for event in timeline {
            guard case .review(let comment, let verdict) = event.kind else {
                items.append(ConversationItem(event: event, threads: []))
                continue
            }
            let threads = byReview[comment.id] ?? []
            if verdict == .commented, comment.isEmpty, threads.isEmpty { continue }
            items.append(ConversationItem(event: event, threads: threads))
        }
        // A thread whose review isn't here stands for itself, at its time. (Not while the timeline is still coming: its
        // review comes with it.)
        if rest.timeline == nil {
            for thread in alone {
                guard let first = thread.comments.first else { continue }
                let words = HostingComment(id: "thread:" + thread.id, author: first.author, created: first.created, markdown: "", html: "")
                let event = TimelineEvent(id: words.id, date: first.created, actor: first.author, kind: .review(words, .commented))
                let at = items.lastIndex { $0.event.date <= event.date }.map { $0 + 1 } ?? 0
                items.insert(ConversationItem(event: event, threads: [thread]), at: at)
            }
        }
        return items
    }
}
