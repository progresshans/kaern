import AppKit
import KaernKit

/// The pull requests of an open repository: what the sidebar's section and the list show.
///
/// The list read last is kept on disk, so it shows at once, and GitHub is asked again
/// - when the tab shows, and when Kaern comes to the front, if the list is older than a minute;
/// - after a push or a fetch;
/// - every few minutes while the tab shows (as often as Settings › General fetches in the background, and not at all when
///   that's off), and every minute while checks run and Kaern is in front.
@MainActor @Observable
final class PullRequestsModel {
    enum Filter: String, CaseIterable {
        case all, mine, review
    }

    /// What the section and the list have to show.
    enum Stage: Equatable {
        case signedOut
        /// The first answer is on its way, and nothing was kept from before.
        case waiting
        /// GitHub refused, or didn't answer, and there's nothing kept to show.
        case refused(HostingProblem)
        case ready
    }

    @ObservationIgnored private(set) weak var repository: RepositoryModel?

    /// The GitHub repository whose pull requests these are; `nil`: the remotes name none, and there's no section.
    private(set) var source: GitHubRepositoryName?
    /// All that the remotes name (more than one: a fork, and the repository it was made from).
    private(set) var sources: [GitHubRepositoryName] = []
    private(set) var isSignedIn = false
    private var lists = PullRequestLists()
    var list: PullRequestList? { lists.list }
    /// When GitHub gave `list`.
    private(set) var readAt: Date?
    /// Why the last read gave no list: `list` is the one from before.
    private(set) var problem: HostingProblem?
    private(set) var isReading = false
    /// The merged and closed ones, read when the list shows them.
    var closed: PullRequestPage? { lists.closed }
    private(set) var isReadingMore = false

    /// Shared by the sidebar's section and the list.
    var filter = Filter.all
    // The list's own.
    var showsClosed = false {
        didSet { if showsClosed != oldValue { readClosedIfShown() } }
    }
    var query = ""
    var oldestFirst = false
    /// Asks the list's filter field to take the keyboard (⌘F).
    var filterFocusRequest = 0
    /// The sign-in sheet over the window.
    var isSigningIn = false
    /// The pull request whose page is open, or was before the list came back.
    private(set) var page: OpenPullRequest?
    /// The last ones that were open, to open again as they were (the newest last).
    @ObservationIgnored private var opened: [OpenPullRequest] = []
    /// Commits on the checked-out branch that the default branch doesn't have, for Create Pull Request…
    private(set) var unmerged: Unmerged?
    /// The pull request of each local branch that has one: an open one, or the one it was merged with, while the branch is
    /// still where it was then.
    private(set) var byBranch: [String: PullRequest] = [:]
    /// What local branches follow, as their configuration has it, and for which branches that was read.
    @ObservationIgnored private var followings: [String: BranchFollowing] = [:]
    @ObservationIgnored private var followed = ""
    @ObservationIgnored private var followingsTask: Task<Void, Never>?
    /// Pull requests of local branches that the list doesn't have (merged ones), and the branches GitHub was asked about.
    @ObservationIgnored private var found: [PullRequest] = []
    @ObservationIgnored private var askedAbout: Set<String> = []
    @ObservationIgnored private var branchTask: Task<Void, Never>?
    /// An action on a pull request's branch went well, and another one comes after it.
    @ObservationIgnored var goesOn = false
    /// Local branches that follow a pull request (`refs/pull/15/head`), not a branch.
    private(set) var follows: [String: Int] = [:]
    /// The open ones of the repository itself, by their branches on its remote ("origin/feature/x").
    private(set) var byRemoteBranch: [String: PullRequest] = [:]

    struct Unmerged: Equatable {
        var branch: String
        var head: String
        var base: String
        /// Where the default branch was on the remote.
        var baseTip: String
        var count: Int
    }

    /// The account `list` was read with.
    @ObservationIgnored private(set) var login: String?
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var moreTask: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var laterTask: Task<Void, Never>?
    /// Waits for the end of GitHub's limit (up to an hour).
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var unmergedTask: Task<Void, Never>?
    /// Asked for while a read was under way that may have begun too early for it (after a push, Refresh).
    @ObservationIgnored private var readsAgain = false
    /// Counts the sources and accounts there were, so an answer about an earlier one isn't shown.
    @ObservationIgnored private var generation = 0

    init(repository: RepositoryModel) {
        self.repository = repository
    }

    var stage: Stage {
        if !isSignedIn { return .signedOut }
        if list != nil { return .ready }
        return problem.map(Stage.refused) ?? .waiting
    }

    /// A read is under way (the debug dump: checks wait for this to clear).
    var isBusy: Bool {
        readTask != nil || moreTask != nil || laterTask != nil || followingsTask != nil || branchTask != nil || goesOn || page?.isBusy == true
    }

    // MARK: Which repository

    /// The remotes were read, the accounts changed, or another repository was chosen.
    func updateSource() {
        guard let repository else { return }
        let servers = Set(GitHubAccess.accounts.map { $0.host.lowercased() })
        let found = GitHubRepositoryName.all(in: repository.remotes, servers: servers)
        if found != sources { sources = found }
        let chosen = Self.choice(for: repository.path)
        let next = found.first { Self.key(of: $0) == chosen } ?? found.first
        let accounts = next.map(GitHubAccess.accounts(for:)) ?? []
        let isSame = next == source && isSignedIn == !accounts.isEmpty && (login == nil || accounts.contains { $0.login == login })
        guard !isSame else { return }
        startOver()
        source = next
        isSignedIn = !accounts.isEmpty
        // Pages stay for when their repository is chosen again, except what an account saw that isn't there anymore.
        drop { page in !GitHubAccess.accounts(for: page.source).contains { $0.login == page.login } }
        // The remote that had them is gone; or the page is of another repository now, and the list says what's in the way.
        if next == nil { repository.leavePullRequests() } else if case .pullRequest = repository.screen { repository.screen = .pullRequests }
        guard let next, !accounts.isEmpty else { return }
        let generation = generation
        readTask = Task { [weak self] in
            // What was kept, then what GitHub has now.
            for account in accounts {
                guard let kept = await PullRequestStore.list(for: next, login: account.login) else { continue }
                guard let self, self.generation == generation else { return }
                self.lists.replace(with: kept.value)
                self.readAt = kept.readAt
                self.login = account.login
                self.refsChanged()
                break
            }
            guard let self, self.generation == generation else { return }
            self.readTask = nil
            let asked = self.readsAgain
            self.readsAgain = false
            if self.repository?.isVisible == true { self.refresh(olderThan: asked ? 0 : Self.freshFor) }
        }
    }

    /// An account signed in or out, or signed in again with another token.
    func accountsChanged() {
        updateSource()
        let isStuck = problem != nil || shownPage?.problem != nil
        for page in opened { page.accountsChanged() }
        if isStuck, repository?.isVisible == true { refresh() }
    }

    /// Shows another of the remotes' repositories, and keeps the choice for this folder.
    func choose(_ name: GitHubRepositoryName) {
        guard let repository, name != source else { return }
        var choices = UserDefaults.kaern.dictionary(forKey: SettingsKey.pullRequestSources) as? [String: String] ?? [:]
        choices[repository.path] = Self.key(of: name)
        UserDefaults.kaern.set(choices, forKey: SettingsKey.pullRequestSources)
        updateSource()
    }

    /// With its server: the same name can be on two.
    private static func key(of source: GitHubRepositoryName) -> String { "\(source.host)/\(source.fullName)" }

    /// What one of `sources` is called: with its server when another one has the same name.
    func title(of source: GitHubRepositoryName) -> String {
        let isAlone = !sources.contains { $0.host != source.host && $0.fullName.caseInsensitiveCompare(source.fullName) == .orderedSame }
        return isAlone ? source.fullName : "\(source.fullName) · \(source.host)"
    }

    private static func choice(for path: String) -> String? {
        (UserDefaults.kaern.dictionary(forKey: SettingsKey.pullRequestSources) as? [String: String])?[path]
    }

    private func startOver() {
        generation += 1
        for task in [readTask, moreTask, laterTask, limitTask, unmergedTask, followingsTask, branchTask] { task?.cancel() }
        page = nil
        readTask = nil
        moreTask = nil
        laterTask = nil
        readsAgain = false
        isReading = false
        isReadingMore = false
        lists = PullRequestLists()
        readAt = nil
        problem = nil
        login = nil
        unmerged = nil
        byBranch = [:]
        byRemoteBranch = [:]
        follows = [:]
        followings = [:]
        followed = ""
        followingsTask = nil
        found = []
        askedAbout = []
        branchTask = nil
        showsClosed = false
        query = ""
    }

    private func drop(_ isGone: (OpenPullRequest) -> Bool) {
        for page in opened where isGone(page) { page.close() }
        opened.removeAll(where: \.isClosed)
    }

    // MARK: Reading

    /// How old a list may be when its tab shows or Kaern comes to the front.
    static let freshFor: TimeInterval = 60

    /// The tab shows, or doesn't anymore.
    func visibilityChanged() {
        timer?.cancel()
        timer = nil
        guard let repository, repository.isVisible else { return }
        refresh(olderThan: Self.freshFor)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
                guard !Task.isCancelled else { return }
                self?.refreshIfDue()
            }
        }
    }

    /// Kaern came to the front, maybe from the browser where a pull request was merged.
    func appBecameActive() {
        if repository?.isVisible == true { refresh(olderThan: Self.freshFor) }
    }

    private func refreshIfDue() {
        guard AppSettings.autoFetch, AutoFetcher.shared.isOnline else { return }
        // What the account may not open isn't asked for by the clock: that's set right on GitHub, and Kaern looks again
        // when it comes to the front after.
        if let problem, problem.isRefusal { return }
        let runs = NSApp.isActive && (list?.open.items.contains { ($0.checks?.pending ?? 0) > 0 } ?? false
            || shownPage?.pull?.checks.map { $0.pending > 0 } == true)
        // A little under the minutes: the timer wakes a moment early or late.
        refresh(olderThan: (runs ? 60 : Double(AppSettings.autoFetchMinutes) * 60) - 15)
    }

    /// A push or a fetch ended. GitHub takes a moment to see what was pushed and to start its checks.
    func remoteChanged(pushed: Bool) {
        guard pushed else {
            refresh(olderThan: 30)
            return
        }
        guard source != nil, isSignedIn else { return }
        laterTask?.cancel()
        laterTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            laterTask = nil
            refresh()
        }
    }

    /// The Mac has a network again.
    func cameOnline() {
        if problem == .unreachable || shownPage?.problem == .unreachable, repository?.isVisible == true { refresh() }
    }

    /// Asks GitHub again, unless the list is from the last `age` seconds.
    func refresh(olderThan age: TimeInterval = 0) {
        guard source != nil, isSignedIn else { return }
        if age == 0 { askedAbout = [] }
        shownPage?.refresh(olderThan: age)
        refreshList(olderThan: age)
    }

    private func refreshList(olderThan age: TimeInterval = 0) {
        guard let source, isSignedIn else { return }
        if age > 0 {
            switch problem {
            case nil:
                if let readAt, Date.now.timeIntervalSince(readAt) < age { return }
            case .limit(let until?) where until > .now:
                // The hour's requests are used up: asking before it's over gives the same answer.
                return
            case .signInTurnedDown:
                // Only signing in again helps, and GitHub locks out an account that keeps trying a dead token.
                return
            default:
                break
            }
        }
        guard readTask == nil else {
            if age == 0 { readsAgain = true }
            return
        }
        let generation = generation
        isReading = true
        readTask = Task { [weak self] in
            await self?.read(source, generation: generation)
            guard let self, self.generation == generation else { return }
            readTask = nil
            isReading = false
            if readsAgain {
                readsAgain = false
                refreshList()
            }
        }
    }

    private func read(_ source: GitHubRepositoryName, generation: Int) async {
        let revision = lists.revision
        let searched = list.flatMap { $0.open.next != nil || !$0.beyond.isEmpty ? $0.repository : nil }
        let wantsClosed = showsClosedOnes
        do {
            let answer = try await ask(about: source, preferring: login) { client, _ in
                async let closedPage = wantsClosed ? client.pullRequestPage(of: source.fullName, closed: true) : nil
                let first = try await client.pullRequests(of: source.fullName, searching: searched)
                var list = first, closed = try await closedPage
                // As many as were loaded with Load More, also meanwhile, so a refresh takes none of them away. (All of them are read
                // again, the closed ones as well: one that was opened again isn't closed anymore.)
                while true {
                    let page: PullRequestPage
                    if let next = list.open.next, list.open.items.count < self.list?.open.items.count ?? 0 {
                        page = try await client.pullRequestPage(of: source.fullName, closed: false, after: next)
                        list = list.appending(page)
                    } else if let some = closed, let next = some.next, some.items.count < self.closed?.items.count ?? 0 {
                        page = try await client.pullRequestPage(of: source.fullName, closed: true, after: next)
                        closed = some.appending(page)
                    } else {
                        break
                    }
                    if page.items.isEmpty { break }
                }
                return (first, list, closed)
            }
            guard self.generation == generation, !Task.isCancelled else { return }
            guard revision == lists.revision else { readsAgain = true; return }
            let (first, list, closed) = answer.value
            let now = Date.now
            let keepClosed = !wantsClosed && showsClosedOnes && login == answer.login
            lists.replace(with: list, closed: closed, keepingClosed: keepClosed)
            readAt = now
            problem = nil
            login = answer.login
            page?.updatePull()
            // Open ones that were asked for by their branches have to be asked for again: the list doesn't say how they stand now.
            if found.contains(where: \.isOpen) {
                found.removeAll(where: \.isOpen)
                askedAbout = []
            }
            PullRequestStore.store(first, readAt: now, for: source, login: answer.login)
            refsChanged()
            // There was something open before, and there isn't now: the page shows the ones closed last.
            if !wantsClosed { readClosedIfShown() }
        } catch {
            guard self.generation == generation, !Task.isCancelled, let problem = error as? HostingProblem else { return }
            guard revision == lists.revision else { readsAgain = true; return }
            self.problem = problem
            if problem.isRefusal {
                // This account can't open the repository (anymore): neither can it here.
                lists.replace(with: nil)
                readAt = nil
                found = []
                askedAbout = []
                byBranch = [:]
                byRemoteBranch = [:]
                if let login { PullRequestStore.remove(source, login: login) }
            }
            if case .limit(let until) = problem { goOn(at: until) }
        }
    }

    /// Asks about a repository with the accounts on its server, one after another: a private one is there for the ones that may
    /// see it. When none may, what the first one was told is what counts.
    func ask<T: Sendable>(about source: GitHubRepositoryName, preferring login: String?,
                          _ request: (GitHubClient, _ login: String) async throws -> T) async throws -> (value: T, login: String) {
        let accounts = GitHubAccess.accounts(for: source).sorted { $0.login == login && $1.login != login }
        var refusal: HostingProblem?
        for account in accounts {
            do {
                return (try await request(try await GitHubAccess.client(for: account), account.login), account.login)
            } catch let problem as HostingProblem where problem.isRefusal || problem == .signInTurnedDown {
                refusal = refusal ?? problem
            }
        }
        throw refusal ?? .signInTurnedDown
    }

    /// Asks with the account a page was read with, and with no other: what's written there is by the one it shows.
    func ask<T: Sendable>(about source: GitHubRepositoryName, as login: String?, _ request: (GitHubClient) async throws -> T) async throws -> T {
        guard let account = GitHubAccess.accounts(for: source).first(where: { $0.login == login }) else { throw HostingProblem.signInTurnedDown }
        return try await request(try await GitHubAccess.client(for: account))
    }

    /// Goes on by itself when GitHub's limit ends.
    func goOn(at date: Date?) {
        limitTask?.cancel()
        guard let date, date > .now else { return }
        let generation = generation
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(date.timeIntervalSinceNow + 1))
            guard let self, !Task.isCancelled, self.generation == generation, repository?.isVisible == true else { return }
            refresh()
        }
    }

    // MARK: Closed ones, and more

    /// The list shows closed ones: with Closed chosen, or because nothing is open.
    private var showsClosedOnes: Bool {
        repository?.screen == .pullRequests && (showsClosed || (list.map { $0.open.total == 0 && $0.closedTotal > 0 } ?? false))
    }

    /// Reads the first page of the closed ones once the list shows them.
    func readClosedIfShown() {
        guard showsClosedOnes, closed == nil, isSignedIn else { return }
        readPage(closed: true)
    }

    /// The next page of what the list shows.
    func readMore() {
        readPage(closed: showsClosed)
    }

    private func readPage(closed isClosed: Bool) {
        guard let source, moreTask == nil, let login, let request = lists.request(closed: isClosed) else { return }
        let generation = generation
        isReadingMore = true
        moreTask = Task { [weak self] in
            let result: Result<PullRequestPage, any Error>
            do {
                guard let self else { return }
                // Pages appended to a list have to belong to the same viewer.
                result = .success(try await ask(about: source, as: login) { client in
                    try await client.pullRequestPage(of: source.fullName, closed: isClosed, after: request.cursor)
                })
            } catch {
                result = .failure(error)
            }
            guard let self, self.generation == generation else { return }
            moreTask = nil
            isReadingMore = false
            // Closed may have been chosen while another page was being read. Never loop on a failed Closed request.
            defer { if !isClosed { readClosedIfShown() } }
            switch lists.disposition(of: request) {
            case .superseded: return
            case .retry:
                if showsClosedOnes == isClosed { readPage(closed: isClosed) }
                return
            case .current: break
            }
            guard self.login == login else { return }
            switch result {
            case .success(let page):
                if lists.append(page, for: request) { refreshList() }
                if !isClosed { updateBranches() }
            case .failure(let error):
                if let problem = error as? HostingProblem {
                    self.problem = problem
                    if case .limit(let until) = problem { goOn(at: until) }
                }
            }
        }
    }

    // MARK: What shows

    /// Open ones that are known: the page, and yours and the ones waiting on you beyond it.
    private var known: [PullRequest] { list.map { $0.open.items + $0.beyond } ?? [] }

    func pullRequest(_ number: Int) -> PullRequest? {
        lists.pullRequest(number)
    }

    private func passes(_ pull: PullRequest, _ filter: Filter) -> Bool {
        switch filter {
        case .all: true
        case .mine: pull.isYours
        case .review: pull.waitsOnYou
        }
    }

    /// The sidebar's rows, newest first, so they keep their places while others are updated. `text`: the sidebar's filter,
    /// which looks through all of them.
    func openRows(matching text: String = "") -> [PullRequest] {
        guard let list else { return [] }
        let rows = text.isEmpty ? (filter == .all ? list.open.items : known.filter { passes($0, filter) }) : known.filter { $0.matches(text) }
        return rows.sorted { $0.number > $1.number }
    }

    /// The list's rows.
    var rows: [PullRequest] {
        guard let list else { return [] }
        let from = showsClosed ? closed?.items ?? [] : filter == .all ? list.open.items : known
        return from.filter { passes($0, filter) && $0.matches(query) }
            .sorted { oldestFirst ? ($0.updated, $0.number) < ($1.updated, $1.number) : ($0.updated, $0.number) > ($1.updated, $1.number) }
    }

    /// The closed ones that show below "No open pull requests", the last closed first.
    var recentlyClosed: [PullRequest] {
        (closed?.items ?? []).sorted { ($0.ended ?? $0.updated) > ($1.ended ?? $1.updated) }
    }

    /// How many a filter shows. `nil`: not known before every closed one is read.
    func count(_ filter: Filter, closed isClosed: Bool = false) -> Int? {
        guard let list else { return nil }
        guard isClosed else { return filter == .all ? list.open.total : foundTotal(filter) ?? known.count { passes($0, filter) } }
        switch filter {
        case .all: return list.closedTotal
        case .review: return 0
        case .mine: return closed.flatMap { $0.next == nil ? $0.items.count { $0.isYours } : nil }
        }
    }

    /// How many of yours, or of the ones waiting on you, GitHub has, when not all of them are here.
    func foundTotal(_ filter: Filter) -> Int? {
        let total = switch filter {
        case .all: nil as Int?
        case .mine: list?.yoursTotal
        case .review: list?.waitingTotal
        }
        // (Load More may have brought the others.)
        return total.flatMap { $0 > known.count { passes($0, filter) } ? $0 : nil }
    }

    // MARK: Branches

    /// The remote that is a repository on GitHub.
    private func info(of source: GitHubRepositoryName) -> RemoteInfo? {
        repository?.remotes.first { RemoteURL($0.fetchURL).flatMap { GitHubRepositoryName($0, servers: [source.host]) }?.isSame(as: source) == true }
    }
    private var sourceRemote: RemoteInfo? { source.flatMap(info) }

    /// The same for git: its name, and what a person calls it.
    func remote(of source: GitHubRepositoryName) -> (address: String, title: String)? { info(of: source).map { ($0.name, $0.name) } }
    var remote: (address: String, title: String)? { source.flatMap(remote(of:)) }

    var git: GitRepository? { repository?.repository }

    /// The open pull request of the checked-out branch.
    var current: PullRequest? { repository?.currentBranch.flatMap { byBranch[$0] }.flatMap { $0.isOpen ? $0 : nil } }

    /// The local branch a pull request is on: the checked-out one before others, then the one with its branch's name.
    func localBranch(of pull: PullRequest) -> String? {
        let names = byBranch.filter { $0.value.number == pull.number }.keys
        if let current = repository?.currentBranch, names.contains(current) { return current }
        return names.contains(pull.headBranch) ? pull.headBranch : names.min()
    }

    /// The branch it comes from as a remote has it here ("origin/feature/x"), when that was fetched.
    func remoteBranch(of pull: PullRequest) -> String? {
        guard !pull.isFromFork, let remote = sourceRemote?.name else { return nil }
        return repository?.refs.remoteBranch(named: "\(remote)/\(pull.headBranch)")?.name
    }

    /// The branches of the repository were read, or the list of pull requests: which belongs to which may have changed.
    func refsChanged() {
        updateUnmerged()
        guard let repository, let git = repository.repository, source != nil else { return }
        // (Of a branch that follows a pull request the refs say nothing: its remote may have another name since, for one.)
        let branches = "\(git.configurationDate?.timeIntervalSince1970 ?? 0)\n" + repository.refs.localBranches.map { "\($0.name) \($0.upstream ?? "")" }.joined(separator: "\n")
        guard branches != followed else { return updateBranches() }
        followed = branches
        followingsTask?.cancel()
        followingsTask = Task { [weak self] in
            let read = await GitCommandTrigger.$current.withValue(.background("Pull requests")) { await git.branchFollowings() }
            guard let self, !Task.isCancelled else { return }
            followings = read
            followingsTask = nil
            let follows = read.compactMapValues(\.pullRequest)
            if follows != self.follows { self.follows = follows }
            updateBranches()
        }
    }

    private func updateBranches() {
        guard let repository, list != nil else { return }
        var next: [String: PullRequest] = [:]
        for branch in repository.refs.localBranches { next[branch.name] = pullRequest(of: branch) }
        if next != byBranch { byBranch = next }
        var remote: [String: PullRequest] = [:]
        if let name = sourceRemote?.name { for pull in known where !pull.isFromFork { remote["\(name)/\(pull.headBranch)"] = pull } }
        if remote != byRemoteBranch { byRemoteBranch = remote }
        askAboutBranches()
    }

    /// The pull request a local branch belongs to: the one from the branch it follows on GitHub, or from the branch with its name
    /// when it follows none.
    private func pullRequest(of branch: Ref) -> PullRequest? {
        guard let (place, name, number) = origin(of: branch) else { return nil }
        let from = (known + found).filter { $0.number == number || (number == nil && $0.headBranch == name && isIn(place, $0)) }
        // One it was merged with says that the branch can go, so only while nothing was added to it.
        return from.first(where: \.isOpen) ?? from.first { $0.state == .merged && $0.headCommit == branch.target }
    }

    /// The branch of a pull request is in `place`: the repository itself, or the fork it's from. Another repository may have a
    /// branch with the same name, also one of the same owner.
    private func isIn(_ place: GitHubRepositoryName, _ pull: PullRequest) -> Bool {
        if let source, place.isSame(as: source) { return !pull.isFromFork }
        // (A fork that this account can't see goes by its owner.)
        return pull.isFromFork && (pull.headRepository ?? "\(pull.headOwner ?? "")/\(place.name)").caseInsensitiveCompare(place.fullName) == .orderedSame
    }

    /// Where a local branch comes from: a branch of the repository or of a fork, or a pull request by its number.
    private func origin(of branch: Ref) -> (place: GitHubRepositoryName, name: String, number: Int?)? {
        guard let repository, let source, list != nil else { return nil }
        guard let following = followings[branch.name] else { return (source, branch.name, nil) }
        let address = repository.remotes.first { $0.name == following.remote }?.fetchURL ?? following.remote
        guard let place = RemoteURL(address).flatMap({ GitHubRepositoryName($0, servers: [source.host]) }), place.host == source.host else { return nil }
        if let number = following.pullRequest { return place.isSame(as: source) ? (place, "", number) : nil }
        return following.branch.map { (place, $0, nil) }
    }

    /// Asks GitHub about the local branches it has seen that no open pull request is known for: they may have been merged. Each
    /// once, until it moves, or Refresh.
    private func askAboutBranches() {
        guard branchTask == nil, problem == nil, readAt != nil, let source, let list, let repository, repository.isVisible else { return }
        var names: Set<String> = [], numbers: Set<Int> = [], asked: [String] = []
        // (A branch that follows nothing was never pushed, as far as is known: its name stays here.)
        for branch in repository.refs.localBranches where byBranch[branch.name] == nil && branch.name != list.defaultBranch && followings[branch.name] != nil {
            let key = branch.name + " " + branch.target
            guard names.count + numbers.count < 40, !askedAbout.contains(key), let (_, name, number) = origin(of: branch) else { continue }
            if let number { numbers.insert(number) } else { names.insert(name) }
            asked.append(key)
        }
        guard !asked.isEmpty else { return }
        askedAbout.formUnion(asked)
        let generation = generation, login = login
        branchTask = Task { [weak self] in
            let answer = try? await self?.ask(about: source, preferring: login) { client, _ in
                try await client.pullRequests(of: source.fullName, from: names.sorted(), numbers: numbers.sorted())
            }.value
            guard let self, self.generation == generation, !Task.isCancelled else { return }
            branchTask = nil
            // (Without an answer they're asked about with the next list.)
            guard let answer else { return askedAbout.subtract(asked) }
            let numbers = Set(answer.map(\.number))
            found = found.filter { !numbers.contains($0.number) } + answer
            updateBranches()
        }
    }

    /// Counts what the checked-out branch has and GitHub's default branch doesn't, for the page without open pull requests.
    private func updateUnmerged() {
        // What's being counted may be another branch's by now.
        unmergedTask?.cancel()
        guard let repository, let git = repository.repository, source != nil, repository.screen == .pullRequests, list?.open.total == 0,
              let base = list?.defaultBranch, let branch = repository.currentBranch, branch != base, let head = repository.status.headID,
              let remote = sourceRemote, let baseTip = repository.refs.remoteBranch(named: "\(remote.name)/\(base)")?.target else {
            if unmerged != nil { unmerged = nil }
            return
        }
        if let unmerged, unmerged.branch == branch, unmerged.head == head, unmerged.base == base, unmerged.baseTip == baseTip { return }
        // (After a new commit the number from before stays until there's the next. Another branch's says nothing of this one.)
        if let unmerged, unmerged.branch != branch { self.unmerged = nil }
        unmergedTask = Task { [weak self] in
            let count = await GitCommandTrigger.$current.withValue(.background("Pull requests")) {
                await git.countCommits(from: baseTip, to: head)
            }
            #if DEBUG
            await repository.debugHold(.unmerged)
            #endif
            guard let self, !Task.isCancelled else { return }
            unmerged = Unmerged(branch: branch, head: head, base: base, baseTip: baseTip, count: count)
        }
    }

    // MARK: One of them

    /// The page in the center, when it's a pull request's.
    var shownPage: OpenPullRequest? {
        guard let page, repository?.screen == .pullRequest(page.number) else { return nil }
        return page
    }

    func isShown(_ page: OpenPullRequest) -> Bool { shownPage === page && repository?.isVisible == true }

    func open(_ pull: PullRequest) { open(pull.number, row: pull) }

    /// Opens a pull request's page in the center. The one that's open already goes back to its conversation.
    func open(_ number: Int, row: PullRequest? = nil) {
        guard let repository, let source, isSignedIn else { return }
        if let shownPage, shownPage.number == number {
            shownPage.side = .conversation
            return
        }
        let row = row ?? pullRequest(number)
        let page = kept(number, of: source, row: row)
        self.page = page
        repository.review = nil
        repository.clearPicks()
        repository.screen = .pullRequest(number)
        page.open(with: row)
    }

    /// What there is of a pull request, read now if it wasn't lately: for a look at it from somewhere else than its page.
    func look(at pull: PullRequest) -> OpenPullRequest? {
        guard let source else { return nil }
        let page = kept(pull.number, of: source, row: pull)
        page.load(with: pull)
        return page
    }

    private func kept(_ number: Int, of source: GitHubRepositoryName, row: PullRequest?) -> OpenPullRequest {
        let page = opened.first { $0.number == number && $0.source == source } ?? OpenPullRequest(number: number, of: source, pull: row, pulls: self)
        opened.removeAll { $0 === page }
        opened.append(page)
        // (One that is sending something stays: opened again, it has to know what became of it.)
        if opened.count > 8, let first = opened.first(where: { $0 !== self.page && $0 !== page && $0.changesUnderWay == 0 }) { drop { $0 === first } }
        return page
    }

    /// A pull request was read by itself: its row says the same, when the list is its repository's.
    func noticed(_ pull: PullRequest, of source: GitHubRepositoryName, as login: String?) {
        guard source == self.source, login == self.login else { return }
        switch lists.notice(pull) {
        case .unchanged: return
        case .updated: updateBranches()
        case .moved:
            // It's in the other list now. (Only the list is read again: the page was just now, and it would come back here.)
            refreshList()
        }
    }

    /// Shows a commit in the graph, when it's in there. `id` may be shortened.
    func showCommit(_ id: String) -> Bool {
        guard let repository, id.count >= 7, let commit = repository.commits.first(where: { $0.id.hasPrefix(id) }) else { return false }
        repository.reveal(commit.id)
        return true
    }

    // MARK: Actions

    /// Shows the list in the center.
    func showList() {
        guard let repository, source != nil else { return }
        repository.review = nil
        repository.clearPicks()
        repository.screen = .pullRequests
    }

    /// The list came to the center.
    func listShown() {
        refresh(olderThan: Self.freshFor)
        readClosedIfShown()
        updateUnmerged()
    }

    func openPage(_ page: URL?) {
        // The address came from the server: a web page, whatever else it may say.
        guard let page, page.scheme == "https" || page.scheme == "http" else { return }
        OpenIn.openLink(page)
    }

    func close() {
        timer?.cancel()
        startOver()
        drop { _ in true }
    }
}
