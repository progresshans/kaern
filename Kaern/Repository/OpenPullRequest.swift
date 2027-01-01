import AppKit
import KaernKit

/// A pull request whose page is open in the center: what GitHub says about it, and where you are in it.
///
/// What was read last is kept on disk, so the page shows at once, also without a connection. While the page shows, it's read
/// again when the list is (`PullRequestsModel.refresh`).
@MainActor @Observable
final class OpenPullRequest {
    enum Side: String { case conversation, changes }

    /// What of the conversation shows.
    enum Filter: String, CaseIterable { case all, unresolved, mine }

    /// A line of the conversation.
    struct Entry: Identifiable {
        enum Content {
            /// `threads`: the ones of them that show. `hasWords`: a review's own text shows, too.
            case item(ConversationItem, threads: [ReviewThread], hasWords: Bool)
            case checks([HostingCheck], date: Date)
        }

        var id: String
        var content: Content
    }

    let number: Int
    /// The repository it's in. (The list may show another one's by the time something of this page is done.)
    let source: GitHubRepositoryName
    @ObservationIgnored private(set) weak var pulls: PullRequestsModel?

    /// What the list knows of it, until the rest is here.
    private(set) var pull: PullRequest?
    private(set) var details: PullRequestDetails?
    /// When GitHub gave `details`.
    private(set) var readAt: Date?
    /// Why the last read gave nothing: `details` are from before, or there are none.
    var problem: HostingProblem?
    private(set) var isReading = false
    /// Every text in it, ready to draw, by its comment's identifier.
    private(set) var texts: [String: RenderedText] = [:]
    /// The conversation as the filter wants it.
    private(set) var entries: [Entry] = []

    // Where you are.
    var side = Side.conversation {
        didSet { if side != oldValue { sideChanged() } }
    }
    var filter = Filter.all {
        didSet { if filter != oldValue { updateEntries() } }
    }
    /// Resolved conversations that are unfolded all the same.
    var unfoldedThreads: Set<String> = []

    // The files, and where the changes are.
    /// (`OpenPullRequest+Changes` makes them.)
    var files: [File] = []
    var fileQuery = ""
    var hidesViewed = false
    var foldedFolders: Set<String> = []
    /// The file the changes are at: the one picked, or scrolled to.
    var currentFile: String?
    var fileRequest: FileRequest?
    /// Only this commit's changes show; `nil`: all of them.
    var commit: String?
    /// The changes git made, and how far they are.
    var changes: PullRequestChanges?
    var changesStage = ChangesStage.none
    @ObservationIgnored var changesTask: Task<Void, Never>?
    @ObservationIgnored var loadingChanges: String?
    /// The commits its changes begin at, as GitHub said for a clone that can't tell (`beginning`).
    @ObservationIgnored var beginnings: [String: String] = [:]
    /// The conversations by file and line.
    var threadPlaces: [String: FileThreads] = [:]
    /// Files folded or opened by hand; the others are open until they're viewed.
    var folds: [String: Bool] = [:]
    /// Files whose outdated conversations show.
    var filesWithOutdated: Set<String> = []

    // Writing (`OpenPullRequest+Writing`).
    // The editor survives closing this tab while a request is in flight.
    @ObservationIgnored private(set) lazy var drafts = PullRequestDraftStore.session(for: self)
    var comment: WrittenText { drafts.comment }
    var reviewWords: WrittenText { drafts.reviewWords }
    var decision: ReviewDecision {
        get { drafts.decision }
        set { drafts.decision = newValue }
    }
    var replies: [String: WrittenText] { drafts.replies }
    var edits: [String: WrittenText] { drafts.edits }
    var lineDrafts: [PullRequestDraft.OnLines] {
        get { drafts.lines }
        set { drafts.lines = newValue }
    }
    var lineTexts: [UUID: WrittenText] { drafts.lineTexts }
    /// The conversation whose answer is being written.
    var replyingTo: String?
    /// The one of `lineDrafts` that is being written.
    var composing: UUID? {
        didSet { if composing != oldValue { updateLinePlaces() } }
    }
    /// Where they are in the changes, by file.
    var linePlaces: [String: [LinePlace]] = [:]
    /// The box that is to have the keyboard.
    var wantsFocus: Box?
    /// Only the other, page-local requests are kept here. The views and debug driver use their names.
    var localWrites: Set<String> = []
    var sending: Set<String> { localWrites.union(drafts.sending.map(\.name)) }
    @ObservationIgnored var switches: [String: Switches] = [:]
    /// Asks the conversation to go to its end, where what was sent is.
    var endRequest = 0
    /// The popovers of the panel: a review, asking for one.
    var isReviewing = false
    var isAsking = false
    /// Who can be asked for a review: once that was looked up, all of them (a hundred at most) or the ones with a name.
    var people: [HostingPerson]?
    @ObservationIgnored var peopleTask: Task<Void, Never>?
    @ObservationIgnored private(set) var changesUnderWay = 0
    @ObservationIgnored private var changeCount = 0

    // On this Mac (`OpenPullRequest+Checkout`).
    /// The popover for checking it out is open.
    var isCheckingOut = false
    /// The files that conflict with the base branch; `nil`: not known (its commits aren't here).
    var conflicts: [String]?
    @ObservationIgnored var conflictsOf = ""

    #if DEBUG
    /// The line whose "+" shows without a pointer over it: "new 27 Sources/A.swift".
    var debugPlus = ""
    #endif

    /// Counts the times the page was opened: its scroll views start at the top each time.
    private(set) var visit = 0

    // What's new since you last looked.
    /// The comments that were there then; other people's others are new. `nil`: nothing is new.
    @ObservationIgnored private var seen: Set<String>?
    /// The ones that were there when the page showed last. (It's read for other places as well, where nobody reads them.)
    @ObservationIgnored private var lastSeen: Set<String>?
    private(set) var newCount = 0
    /// The line of the conversation they start at.
    private(set) var firstNew: String?
    /// They've been seen: the way to them goes, the line above them stays until the page is left.
    var hasSeenNew = false
    /// Asks the conversation to go to where they start.
    var newRequest = 0

    /// The account the page was read with, which is the one that writes on it.
    @ObservationIgnored private(set) var login: String?
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var againTask: Task<Void, Never>?
    /// Forced reads during a request coalesce into one read after the last write.
    @ObservationIgnored private var readsAgain = false
    @ObservationIgnored private var awaitingRead: [CheckedContinuation<Void, Never>] = []
    /// How often GitHub was still working out whether it can be merged.
    @ObservationIgnored private var mergingTries = 0
    @ObservationIgnored private var hasLookedOnDisk = false
    @ObservationIgnored private(set) var isClosed = false

    init(number: Int, of source: GitHubRepositoryName, pull: PullRequest?, pulls: PullRequestsModel) {
        self.number = number
        self.source = source
        self.pull = pull
        self.pulls = pulls
    }

    var isBusy: Bool { readTask != nil || loadingChanges != nil }
    var isOpen: Bool { pull?.isOpen ?? false }
    /// `nil`: what the token can't read, or isn't here yet.
    var checks: [HostingCheck]? { details?.completeChecks }

    // MARK: Coming and going

    /// The page comes to the center: the conversation, from its top.
    func open(with row: PullRequest?) {
        visit += 1
        side = .conversation
        filter = .all
        unfoldedThreads = []
        fileQuery = ""
        hidesViewed = false
        currentFile = nil
        fileRequest = nil
        folds = [:]
        filesWithOutdated = []
        if commit != nil {
            commit = nil
            updateFiles()
        }
        startWriting()
        HostingImages.shared.pageOpened()
        hasSeenNew = false
        if hasLookedOnDisk { look(after: lastSeen ?? Self.comments(in: details)) }
        load(with: row)
    }

    /// Reads it: what was kept on disk at first, then what GitHub has, unless that's from a moment ago.
    func load(with row: PullRequest?) {
        if details == nil { pull = row ?? pull } else { updatePull() }
        guard !hasLookedOnDisk else {
            refresh(olderThan: isOlder(than: row) ? 0 : PullRequestsModel.freshFor)
            return
        }
        hasLookedOnDisk = true
        guard let pulls else { return }
        let logins = [pulls.login].compactMap(\.self) + GitHubAccess.accounts(for: source).map(\.login).filter { $0 != pulls.login }
        readTask = Task { [weak self, number, source] in
            // What was kept, then what GitHub has now.
            for login in logins {
                guard let kept = await PullRequestStore.details(number, of: source, login: login) else { continue }
                let texts = await Self.render(kept.value.comments, known: [:], server: source.server)
                guard let self, !Task.isCancelled else { return }
                self.login = login
                show(kept.value, texts: texts, readAt: kept.readAt)
                lastSeen = lastSeen ?? Self.comments(in: kept.value)
                look(after: lastSeen)
                break
            }
            guard let self, !Task.isCancelled else { return }
            readTask = nil
            // (Refresh may have been chosen meanwhile.)
            let asked = readsAgain
            readsAgain = false
            refresh(olderThan: asked || isOlder(than: row) ? 0 : PullRequestsModel.freshFor)
            finishWaitingIfIdle()
        }
    }

    /// The list saw a later version than the page has.
    private func isOlder(than row: PullRequest?) -> Bool {
        guard let row, let details else { return false }
        return row.updated > details.pull.updated || row.headCommit != details.pull.headCommit
    }

    /// Someone signed in or out. What GitHub turned down may go through now, also on a page that isn't open just then.
    func accountsChanged() {
        if problem == .signInTurnedDown { problem = nil }
    }

    /// The repository closes, or its account signed out.
    func close() {
        isClosed = true
        readTask?.cancel()
        // (One that was cancelled doesn't come back to say that it's over.)
        readTask = nil
        isReading = false
        readsAgain = false
        finishWaitingIfIdle()
        againTask?.cancel()
        peopleTask?.cancel()
        changesTask?.cancel()
        loadingChanges = nil
    }

    // MARK: Reading

    func willWrite() { changesUnderWay += 1 }

    func didWrite() {
        changesUnderWay -= 1
        changeCount += 1
    }

    func writtenElsewhere() {
        changeCount += 1
        refresh()
    }

    /// A stale success, account fallback and failure all follow the same rule. In particular a late refusal
    /// must not remove a newer page or its cache.
    private func acceptsRead(from revision: Int) -> Bool {
        guard !Task.isCancelled, !isClosed else { return false }
        guard changesUnderWay == 0, changeCount == revision else {
            readsAgain = true
            return false
        }
        return true
    }

    func readAfterWriting(ifNeeded requested: Bool) {
        if requested || readsAgain { refresh() }
    }

    /// Asks GitHub again, unless what's here is from the last `age` seconds.
    func refresh(olderThan age: TimeInterval = 0) {
        guard !isClosed, let pulls, pulls.isSignedIn else {
            readsAgain = false
            finishWaitingIfIdle()
            return
        }
        if age > 0 {
            switch problem {
            case nil: if let readAt, Date.now.timeIntervalSince(readAt) < age { return }
            case .limit(let until?) where until > .now: return
            case .signInTurnedDown: return
            default: break
            }
        }
        guard readTask == nil, changesUnderWay == 0 else {
            if age == 0 { readsAgain = true }
            return
        }
        readsAgain = false
        isReading = true
        readTask = Task { [weak self] in
            await self?.read()
            guard let self, !Task.isCancelled else { return }
            readTask = nil
            isReading = false
            if readsAgain { refresh() }
            finishWaitingIfIdle()
        }
    }

    private func read() async {
        guard let pulls else { return }
        // The first time what's there shows as it comes: a long conversation has many pages. Later it stands until all of it is new.
        let showsParts = details == nil
        let changesBefore = changeCount
        do {
            let answer = try await pulls.ask(about: source, preferring: login) { client, login in
                var details = try await client.pullRequestDetails(of: source.fullName, number: number)
                while details.isPartial {
                    if showsParts {
                        let texts = await Self.render(details.comments, known: texts, server: source.server)
                        if acceptsRead(from: changesBefore) {
                            // (What's there can be written on, with the account it was read with.)
                            self.login = login
                            show(details, texts: texts, readAt: readAt)
                        }
                    }
                    try Task.checkCancellation()
                    details = try await client.rest(of: details)
                }
                return details
            }
            // (What takes time comes first: from here on nothing comes in between.)
            let now = Date.now, rendered = await Self.render(answer.value.comments, known: texts, server: source.server)
            #if DEBUG
            await pulls.repository?.debugHold(.pullPage)
            #endif
            guard acceptsRead(from: changesBefore) else { return }
            login = answer.login
            problem = nil
            HostingImages.shared.tryAgain()
            let before = showsParts ? nil : details
            show(answer.value, texts: rendered, readAt: now)
            // Comments that came in while the page was open are new as well.
            if seen == nil { look(after: Self.comments(in: before)) }
            PullRequestStore.store(answer.value, readAt: now, for: source, login: answer.login)
            pulls.noticed(answer.value.pull, of: source, as: answer.login)
            drafts.reconcile(answer.value, as: answer.login, isBehind: isBehind)
            askAgainAboutMerging()
        } catch {
            guard acceptsRead(from: changesBefore), let problem = error as? HostingProblem else { return }
            self.problem = problem
            if case .limit(let until) = problem { pulls.goOn(at: until) }
            if problem.isRefusal {
                // This account can't open it (anymore): neither can it here.
                if let login { PullRequestStore.remove(number, of: source, login: login) }
                details = nil
                readAt = nil
                texts = [:]
                updateFiles()
                updateEntries()
            }
        }
    }

    /// A first comment on a line doesn't come back with the mutation. Wait for a fresh read, including one
    /// deferred by another writer. Closing the tab also releases the sender so it can acknowledge the draft.
    func reread() async {
        refresh()
        guard readTask != nil || readsAgain else { return }
        await withCheckedContinuation { awaitingRead.append($0) }
    }

    private func finishWaitingIfIdle() {
        guard readTask == nil, !readsAgain else { return }
        for waiter in awaitingRead { waiter.resume() }
        awaitingRead.removeAll()
    }

    /// Shows what was sent, before GitHub is read again.
    func change(_ body: (inout PullRequestDetails) -> Void) {
        guard !isClosed, var changed = details else { return }
        changeCount += 1
        body(&changed)
        var texts = texts
        for comment in changed.comments where texts[comment.id]?.html != comment.html {
            texts[comment.id] = RenderedText(html: comment.html, server: source.server)
        }
        show(changed, texts: texts, readAt: readAt)
        // (After its account signed out the list is another one's.)
        pulls?.noticed(changed.pull, of: source, as: login)
    }

    /// What's known of it: what GitHub says about it, and what only the list knows.
    func updatePull() {
        guard let details else { return }
        let row = pulls?.source == source ? pulls?.pullRequest(number) : nil
        let known = details.pull.knowing(row ?? pull)
        if known != pull { pull = known }
    }

    private func show(_ details: PullRequestDetails, texts: [String: RenderedText], readAt: Date?) {
        self.readAt = readAt
        self.texts = texts
        if details != self.details {
            self.details = details
            updatePull()
            updateFiles()
            updateLinePlaces()
            loadChanges()
            findConflicts()
        }
        if pulls?.shownPage === self { lastSeen = Self.comments(in: details) }
        updateEntries()
    }

    /// GitHub works out whether a pull request can be merged after every change to either branch, and says "unknown" until then.
    private func askAgainAboutMerging() {
        againTask?.cancel()
        guard isOpen, details?.merging == .unknown, mergingTries < 4 else {
            if details?.merging != .unknown { mergingTries = 0 }
            return
        }
        mergingTries += 1
        againTask = Task { [weak self, mergingTries] in
            try? await Task.sleep(for: .seconds(2 * mergingTries))
            guard let self, !Task.isCancelled, pulls?.isShown(self) == true else { return }
            refresh()
        }
    }

    @concurrent
    nonisolated private static func render(_ comments: [HostingComment], known: [String: RenderedText], server: URL) async -> [String: RenderedText] {
        var texts: [String: RenderedText] = [:]
        for comment in comments {
            if let text = known[comment.id], text.html == comment.html { texts[comment.id] = text } else { texts[comment.id] = RenderedText(html: comment.html, server: server) }
        }
        return texts
    }

    // MARK: The conversation

    /// How many comments there are, the description aside.
    var commentCount: Int {
        guard let details else { return 0 }
        let said = details.timeline.count {
            switch $0.kind {
            case .comment: true
            case .review(let words, _): !words.isEmpty
            default: false
            }
        }
        return said + details.sharedThreads.reduce(0) { $0 + $1.commentCount - $1.comments.count(where: \.isPending) }
    }

    var unresolvedCount: Int { details?.sharedThreads.count { !$0.isResolved } ?? 0 }

    /// The event that closed it last (it may have been closed and opened again before).
    var lastClosing: String? { details?.timeline.last { $0.kind == .closed }?.id }

    private func updateEntries() {
        guard let details else {
            entries = []
            return
        }
        var entries: [Entry] = []
        for item in details.conversation {
            switch (filter, item.event.kind) {
            case (.all, .review(let words, _)):
                entries.append(Entry(id: item.id, content: .item(item, threads: item.threads, hasWords: !words.isEmpty)))
            case (.all, _):
                entries.append(Entry(id: item.id, content: .item(item, threads: [], hasWords: true)))
            case (.unresolved, .review):
                let open = item.threads.filter { !$0.isResolved }
                if !open.isEmpty { entries.append(Entry(id: item.id, content: .item(item, threads: open, hasWords: false))) }
            case (.mine, .review(let words, _)):
                let isYours = words.isYours
                let threads = isYours ? item.threads : item.threads.filter { $0.comments.contains(where: \.isYours) }
                if isYours || !threads.isEmpty { entries.append(Entry(id: item.id, content: .item(item, threads: threads, hasWords: isYours && !words.isEmpty))) }
            case (.mine, .comment(let comment)) where comment.isYours:
                entries.append(Entry(id: item.id, content: .item(item, threads: [], hasWords: true)))
            default: break
            }
        }
        // How the checks went, at the time they were done.
        if filter == .all, let checks = details.completeChecks?.filter({ $0.outcome != .skipped }), !checks.isEmpty {
            let isDone = !checks.contains { $0.outcome == .running || $0.outcome == .waiting }
            let times = checks.compactMap { isDone ? $0.finished ?? $0.started : $0.started }
            if let date = isDone ? times.max() : times.min() {
                let at = entries.lastIndex { if case .item(let item, _, _) = $0.content { item.event.date <= date } else { false } }.map { $0 + 1 } ?? 0
                entries.insert(Entry(id: "checks", content: .checks(checks, date: date)), at: at)
            }
        }
        self.entries = entries
        updateNew()
    }

    // MARK: What's new

    /// What was there when you looked last: by the comments themselves, not by a time (this Mac's clock isn't GitHub's).
    private func look(after comments: Set<String>?) {
        seen = comments
        updateNew()
        if newCount == 0 { seen = nil }
    }

    private static func comments(in details: PullRequestDetails?) -> Set<String>? { details.map { Set($0.comments.map(\.id)) } }

    private func updateNew() {
        guard let seen else {
            newCount = 0
            firstNew = nil
            return
        }
        func isNew(_ comment: HostingComment) -> Bool { !comment.isYours && !comment.isEmpty && !seen.contains(comment.id) }
        var count = 0, first: String?
        for entry in entries {
            guard case .item(let item, let threads, _) = entry.content else { continue }
            var here = threads.reduce(0) { $0 + $1.comments.count(where: isNew) }
            switch item.event.kind {
            case .comment(let comment), .review(let comment, _): here += isNew(comment) ? 1 : 0
            default: break
            }
            if here > 0, first == nil { first = entry.id }
            count += here
        }
        newCount = count
        firstNew = first
    }

    // MARK: The other side

    private func sideChanged() {
        guard side == .changes else { return }
        if currentFile == nil { currentFile = files.first?.path }
        if case .failed = changesStage { changesStage = .none }
        loadChanges()
    }

    // MARK: Actions

    /// A link in a text: a pull request of this repository opens here, a commit that's here shows in the graph, an address to write
    /// to is the mail app's, and the rest is the browser's.
    func openLink(_ url: URL) {
        if url.scheme?.lowercased() == "mailto" { return OpenIn.openLink(url) }
        guard let pulls, url.host()?.lowercased() == source.host else {
            pulls?.openPage(url)
            return
        }
        let parts = url.path().split(separator: "/").map(String.init)
        let isHere = parts.count >= 4 && "\(parts[0])/\(parts[1])".caseInsensitiveCompare(details?.repository ?? source.fullName) == .orderedSame
        if isHere, parts.count == 4, parts[2] == "pull", let number = Int(parts[3]), url.fragment() == nil {
            pulls.open(number)
        } else if isHere, parts[2] == "commit" || parts[2] == "commits", pulls.showCommit(parts[3]) {
            return
        } else {
            pulls.openPage(url)
        }
    }
}

extension GitHubRepositoryName {
    /// Where links in its texts lead that name no server.
    var server: URL { URL(string: "https://\(host)") ?? URL(string: "https://github.com")! }
}
