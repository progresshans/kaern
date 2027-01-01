import Foundation

// MARK: - Where the pull requests are

/// A repository on GitHub: github.com, or a company's own GitHub Enterprise server.
public struct GitHubRepositoryName: Sendable, Hashable, Codable {
    /// "github.com", in lowercase.
    public var host: String
    public var owner: String
    public var name: String

    public init(host: String, owner: String, name: String) {
        self.host = host
        self.owner = owner
        self.name = name
    }

    /// "owner/name".
    public var fullName: String { "\(owner)/\(name)" }
    /// The repository's pull requests in the browser.
    public var pullRequestsPage: URL? { URL(string: "https://\(host)/\(fullName)/pulls") }
    /// The same, with only the open ones that are yours, or that wait on your review.
    public var yoursPage: URL? { pullRequestsPage?.appending(queryItems: [URLQueryItem(name: "q", value: "is:open is:pr author:@me")]) }
    public var waitingPage: URL? { pullRequestsPage?.appending(queryItems: [URLQueryItem(name: "q", value: "is:open is:pr review-requested:@me")]) }

    /// The repository a remote's address names, when it's on GitHub: github.com, a host with "github" in its name, or one
    /// of `servers` (GitHub Enterprise servers someone signed in to).
    public init?(_ remote: RemoteURL, servers: Set<String> = []) {
        var host = remote.host.lowercased()
        // ssh over port 443, and the aliases ~/.ssh/config gives github.com for a second key (github.com-work, github-work,
        // work.github.com).
        let isAlias = remote.isSSH && host.contains("github")
            && (!host.contains(".") || host.hasPrefix("github.com-") || host.hasPrefix("github.com_") || host.hasSuffix(".github.com"))
        if isAlias || host == "www.github.com" { host = "github.com" }
        guard host.contains("github") || servers.contains(host) else { return nil }
        let parts = remote.repositoryPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 2, parts.allSatisfy({ $0 != "." && $0 != ".." }) else { return nil }
        self.init(host: host, owner: parts[0], name: parts[1])
    }

    /// GitHub's names don't tell upper case from lower.
    public func isSame(as other: GitHubRepositoryName) -> Bool {
        host == other.host && fullName.caseInsensitiveCompare(other.fullName) == .orderedSame
    }

    /// The GitHub repositories the remotes name, the one whose pull requests matter most first: `upstream` (a fork's pull
    /// requests go to the repository it was made from), then `origin`, then the others in their order.
    public static func all(in remotes: [RemoteInfo], servers: Set<String> = []) -> [GitHubRepositoryName] {
        let first = ["upstream", "origin"].compactMap { name in remotes.first { $0.name == name } }
        let rest = remotes.filter { $0.name != "upstream" && $0.name != "origin" }
        var found: [GitHubRepositoryName] = []
        for remote in first + rest {
            guard let url = RemoteURL(remote.fetchURL), let name = GitHubRepositoryName(url, servers: servers),
                  !found.contains(where: { $0.isSame(as: name) }) else { continue }
            found.append(name)
        }
        return found
    }
}

// MARK: - Models

/// Someone on GitHub, or a bot.
public struct HostingPerson: Sendable, Hashable, Codable {
    public var login: String
    /// The name on the profile, when there is one.
    public var name: String?

    public init(login: String, name: String? = nil) {
        self.login = login
        self.name = name?.trimmingCharacters(in: .whitespaces).isEmpty == false ? name : nil
    }

    public var displayName: String { name ?? login }

    /// GitHub shows an account that was deleted as "ghost".
    static let ghost = HostingPerson(login: "ghost")
}

/// How many checks a pull request's last commit has, and how they went. Skipped ones aren't counted.
public struct ChecksSummary: Sendable, Hashable, Codable {
    public var passed: Int
    public var failed: Int
    public var pending: Int

    public init(passed: Int = 0, failed: Int = 0, pending: Int = 0) {
        self.passed = passed
        self.failed = failed
        self.pending = pending
    }

    public var total: Int { passed + failed + pending }
}

/// The review state the list shows, most important first.
public enum ReviewSummary: String, Sendable, Hashable, Codable {
    /// Your review is asked for.
    case waitingOnYou
    case changesRequested
    case approved
    /// Someone else's is asked for, or the branch's rules want one (more).
    case waitingForReview
    /// Reviewed, with neither an approval nor a request for changes.
    case commented
    case noReviews
}

public struct PullRequest: Sendable, Hashable, Identifiable, Codable {
    public enum State: String, Sendable, Hashable, Codable {
        case open, closed, merged
    }

    /// Someone who reviewed the pull request or is asked to.
    public struct Reviewer: Sendable, Hashable, Codable {
        public enum Verdict: String, Sendable, Hashable, Codable {
            case requested, approved, changesRequested, commented
        }

        public var person: HostingPerson
        public var verdict: Verdict

        public init(person: HostingPerson, verdict: Verdict) {
            self.person = person
            self.verdict = verdict
        }
    }

    public var number: Int
    public var title: String
    public var page: URL
    public var state: State
    public var isDraft: Bool
    public var created: Date
    public var updated: Date
    /// When it was merged or closed.
    public var ended: Date?
    public var author: HostingPerson
    public var isYours: Bool
    /// The changes come from another repository (a fork).
    public var isFromFork: Bool
    /// The branch with the changes, the account it's in (`nil` once the fork was deleted), and its last commit.
    public var headBranch: String
    public var headOwner: String?
    /// The repository it's in ("owner/name"); `nil` once that was deleted, or when this account can't see it.
    public var headRepository: String?
    public var headCommit: String
    /// The branch the changes go into.
    public var baseBranch: String
    /// `nil`: the token can't read them.
    public var checks: ChecksSummary?
    public var reviewers: [Reviewer]
    public var review: ReviewSummary
    /// A team is asked to review it, which may be one of yours: only GitHub's search knows (``PullRequestList/beyond``).
    public var asksTeam: Bool

    public var id: Int { number }
    public var isOpen: Bool { state == .open }
    /// Your review is asked for.
    public var waitsOnYou: Bool { review == .waitingOnYou }
    /// Someone's is.
    var asksSomeone: Bool { asksTeam || reviewers.contains { $0.verdict == .requested } }

    /// Its branch is in `place` ("owner/name"), which is the repository itself (`home`) or a fork of it. Another one may have a
    /// branch of the same name, also one of the same owner. (A fork that's gone, or that this account can't see, goes by its owner.)
    public func isFrom(_ place: String, home: String) -> Bool {
        guard place.caseInsensitiveCompare(home) != .orderedSame else { return !isFromFork }
        let its = headRepository ?? "\(headOwner ?? "")/\(place.split(separator: "/").last ?? "")"
        return isFromFork && its.caseInsensitiveCompare(place) == .orderedSame
    }

    /// "sungho-lee:fix/shortfall-markers" for a fork, the branch's own name otherwise.
    public var headLabel: String {
        isFromFork ? "\(headOwner ?? "unknown"):\(headBranch)" : headBranch
    }

    /// "pr/15-shortfall-markers" for a fork, the branch's own name otherwise.
    public var suggestedLocalBranch: String {
        guard isFromFork else { return headBranch }
        let last = headBranch.split(separator: "/").last.map(String.init) ?? headBranch
        return "pr/\(number)-\(last)"
    }

    /// Where the pull request stands, as its icon's color says it.
    public enum Standing: String, Sendable, Hashable {
        /// A check failed, or changes are asked for.
        case failing
        /// Nothing is waited for: the checks passed and it's approved, or it's yours, nobody was asked and no rule wants a review.
        case ready
        case waiting
        /// A draft nothing is wrong with.
        case draft
        case merged, closed
    }

    /// The list and the open page agree even when only GitHub's counts are available.
    public enum CheckState: Sendable, Equatable {
        case unknown, empty, pending, passed
        case failing(Int)
    }

    public var checkState: CheckState {
        guard let checks else { return .unknown }
        if checks.failed > 0 { return .failing(checks.failed) }
        if checks.pending > 0 { return .pending }
        return checks.passed > 0 ? .passed : .empty
    }

    public var hasRequiredReview: Bool {
        review == .approved || (isYours && (review == .noReviews || review == .commented))
    }

    public var standing: Standing {
        switch state {
        case .merged: return .merged
        case .closed: return .closed
        case .open: break
        }
        if case .failing = checkState { return .failing }
        if review == .changesRequested { return .failing }
        if isDraft { return .draft }
        return hasRequiredReview && (checkState == .passed || checkState == .empty) ? .ready : .waiting
    }

    /// With what only the list knows of it (`row`): that a team that's asked to review it is one of yours. GitHub's search says
    /// that, and an answer about the pull request alone doesn't.
    public func knowing(_ row: PullRequest?) -> PullRequest {
        guard isOpen, asksTeam, let row, row.asksTeam, row.waitsOnYou else { return self }
        var known = self
        known.review = .waitingOnYou
        return known
    }

    /// What a filter field looks for: `text` in the number ("15", "#15"), the title, the author or the branch.
    public func matches(_ text: String) -> Bool {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return true }
        if wanted.hasPrefix("#") { return "#\(number)".hasPrefix(wanted) }
        return String(number).hasPrefix(wanted)
            || [title, author.login, author.name ?? "", headBranch].contains { $0.localizedCaseInsensitiveContains(wanted) }
    }
}

/// One stretch of a repository's pull requests, the last updated first.
public struct PullRequestPage: Sendable, Hashable, Codable {
    public var items: [PullRequest]
    /// How many there are on GitHub.
    public var total: Int
    /// Where the next page starts; `nil` when these are the last ones.
    public var next: String?

    public init(items: [PullRequest] = [], total: Int = 0, next: String? = nil) {
        self.items = items
        self.total = total
        self.next = next
    }

    /// With the page after this one behind it. A pull request that moved up since is in both: the later answer has it as
    /// it is now, at the place it has here.
    public func appending(_ page: PullRequestPage) -> PullRequestPage {
        var merged = items
        for item in page.items {
            if let at = merged.firstIndex(where: { $0.number == item.number }) { merged[at] = item } else { merged.append(item) }
        }
        return PullRequestPage(items: merged, total: page.total, next: page.next)
    }

}

/// A repository's open pull requests, how many are closed, and who is asking.
public struct PullRequestList: Sendable, Hashable, Codable {
    /// "owner/name" as GitHub writes it (a renamed repository's new name).
    public var repository: String
    public var defaultBranch: String?
    public var viewer: HostingPerson
    public var open: PullRequestPage
    public var closedTotal: Int
    /// Open ones of yours or waiting on you that aren't in `open`: it is one page, the last updated. They're looked for
    /// when there are more, or when a team is asked to review (GitHub's search knows whose teams those are).
    public var beyond: [PullRequest]
    /// How many of yours and of the ones waiting on you GitHub has, when that's more than the search reads of each: then not all
    /// of them are here. `nil`: they are.
    public var yoursTotal: Int?
    public var waitingTotal: Int?

    public init(repository: String, defaultBranch: String? = nil, viewer: HostingPerson, open: PullRequestPage, closedTotal: Int = 0,
                beyond: [PullRequest] = []) {
        self.repository = repository
        self.defaultBranch = defaultBranch
        self.viewer = viewer
        self.open = open
        self.closedTotal = closedTotal
        self.beyond = beyond
    }

    /// `open` doesn't say by itself which ones are yours or wait on you.
    var needsSearch: Bool { open.next != nil || open.items.contains(where: \.asksTeam) }

    /// With the next page of the open ones. One that was looked for beyond the pages before is in there once, with what the
    /// search knows of it.
    public func appending(_ page: PullRequestPage) -> PullRequestList {
        let known = Dictionary((open.items + beyond).map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        var page = page, list = self
        page.items = page.items.map { $0.knowing(known[$0.number]) }
        list.open = open.appending(page)
        let there = Set(list.open.items.map(\.number))
        list.beyond.removeAll { there.contains($0.number) }
        return list
    }

    /// Adds what the search for yours and for the ones waiting on you found: the last updated of each, and how many there are.
    mutating func add(_ found: YourPullRequests) {
        let (yours, waiting) = (found.yours, found.waiting)
        yoursTotal = found.yoursTotal > yours.count ? found.yoursTotal : nil
        waitingTotal = found.waitingTotal > waiting.count ? found.waitingTotal : nil
        let waitingNumbers = Set(waiting.map(\.number))
        // The search lags a little behind: right after your review it still has the pull request. So a request to you by
        // name goes by the pull request itself, and the search decides only where a team is asked.
        for at in open.items.indices where open.items[at].asksTeam && waitingNumbers.contains(open.items[at].number) {
            open.items[at].review = .waitingOnYou
        }
        var seen = Set(open.items.map(\.number))
        beyond = []
        for var item in waiting + yours where item.isOpen && seen.insert(item.number).inserted {
            if item.asksTeam, waitingNumbers.contains(item.number) { item.review = .waitingOnYou }
            beyond.append(item)
        }
        beyond.sort { $0.updated > $1.updated }
    }
}

/// What GitHub's search found.
struct YourPullRequests {
    var yours: [PullRequest]
    var waiting: [PullRequest]
    var yoursTotal: Int
    var waitingTotal: Int
}

// MARK: - Asking GitHub

extension GitHubClient {
    /// How many pull requests one request reads. GitHub works about 60 ms on each (its checks, reviews and rules), and
    /// past a hundred it answers with gaps ("Resource limits for this query exceeded").
    static let openPage = 50
    static let closedPage = 30

    /// What the list shows of a pull request. No fields of `Team`: a token without the `read:org` scope gets no answer at
    /// all to a query that names one.
    static let pullRequestFields = """
    fragment Row on PullRequest {
      number title url state isDraft createdAt updatedAt closedAt mergedAt
      author { ...Person }
      viewerDidAuthor isCrossRepository headRefName headRefOid baseRefName
      headRepositoryOwner { login } headRepository { nameWithOwner }
      reviewDecision
      reviewRequests(first: 100) { nodes { requestedReviewer { __typename ...Person } } }
      latestReviews(first: 100) { nodes { state author { ...Person } } }
      latestOpinionatedReviews(first: 100) { nodes { state author { ...Person } } }
      statusCheckRollup { contexts(first: 1) { checkRunCountsByState { state count } statusContextCountsByState { state count } } }
    }
    fragment Person on Actor { login ... on User { name } }
    """

    private static let newestFirst = "orderBy: {field: UPDATED_AT, direction: DESC}"

    /// The open pull requests of `repository` ("owner/name"), one page of them. `searched`: the name GitHub gave the list read
    /// last, when that one needed the search as well (``PullRequestList/beyond``): then both are asked at the same time.
    public func pullRequests(of repository: String, searching searched: String? = nil) async throws -> PullRequestList {
        guard let (owner, name) = Self.split(repository) else { throw HostingProblem.notFound }
        async let search = searchYours(searched)
        let answer = try await graphQL("""
        query PullRequests($owner: String!, $name: String!, $count: Int!) {
          viewer { login name }
          repository(owner: $owner, name: $name) {
            nameWithOwner
            defaultBranchRef { name }
            open: pullRequests(states: OPEN, first: $count, \(Self.newestFirst)) {
              totalCount pageInfo { hasNextPage endCursor } nodes { ...Row }
            }
            closed: pullRequests(states: [CLOSED, MERGED]) { totalCount }
          }
        }
        \(Self.pullRequestFields)
        """, variables: ["owner": owner, "name": name, "count": Self.openPage], as: ListData.self)
        guard let found = answer.data.repository else { throw answer.problem }
        let viewer = answer.data.viewer.person
        var list = PullRequestList(
            repository: found.nameWithOwner, defaultBranch: found.defaultBranchRef?.name, viewer: viewer,
            open: found.open.page(viewer: viewer, errors: answer.errors), closedTotal: found.closed.totalCount)
        if list.needsSearch {
            // A search that fails leaves the list as it is: only what GitHub has beyond this page is missing then. (A
            // renamed repository is searched by its new name: only that one is found.)
            let result = if searched == found.nameWithOwner { await search } else { await searchYours(found.nameWithOwner) }
            if let result { list.add(result) }
        }
        try Task.checkCancellation()
        return list
    }

    /// One page of the open or the closed ones, after `cursor` (``PullRequestPage/next``), or from the start.
    public func pullRequestPage(of repository: String, closed: Bool, after cursor: String? = nil) async throws -> PullRequestPage {
        guard let (owner, name) = Self.split(repository) else { throw HostingProblem.notFound }
        var variables: [String: Any] = ["owner": owner, "name": name, "count": closed ? Self.closedPage : Self.openPage]
        if let cursor { variables["after"] = cursor }
        let answer = try await graphQL("""
        query PullRequestPage($owner: String!, $name: String!, $count: Int!, $after: String) {
          viewer { login name }
          repository(owner: $owner, name: $name) {
            pullRequests(states: \(closed ? "[CLOSED, MERGED]" : "OPEN"), first: $count, after: $after, \(Self.newestFirst)) {
              totalCount pageInfo { hasNextPage endCursor } nodes { ...Row }
            }
          }
        }
        \(Self.pullRequestFields)
        """, variables: variables, as: PageData.self)
        guard let found = answer.data.repository else { throw answer.problem }
        return found.pullRequests.page(viewer: answer.data.viewer.person, errors: answer.errors)
    }

    /// A branch on this Mac as pull requests know it: where it is on GitHub, what it's called there, and its last commit here.
    public struct HeadBranch: Sendable, Hashable {
        /// "owner/name": the repository itself, or a fork.
        public var repository: String
        public var name: String
        public var commit: String

        public init(repository: String, name: String, commit: String) {
            self.repository = repository
            self.name = name
            self.commit = commit
        }

        /// The open one from it, or one it was merged with as it is here.
        fileprivate func belongs(to pull: PullRequest, home: String) -> Bool {
            pull.headBranch == name && pull.isFrom(repository, home: home) && (pull.isOpen || pull.headCommit == commit)
        }
    }

    /// The pull requests local branches belong to, open or merged: from each of `branches`, and the ones with `numbers`. What
    /// there's none for isn't in the answer. (Some that are from another fork's branch of the same name may be.)
    public func pullRequests(of repository: String, from branches: [HeadBranch], numbers: [Int] = []) async throws -> [PullRequest] {
        guard let (owner, name) = Self.split(repository) else { throw HostingProblem.notFound }
        guard !branches.isEmpty || !numbers.isEmpty else { return [] }
        var variables: [String: Any] = ["owner": owner, "name": name]
        let heads = Set(branches.map(\.name)).sorted()
        for (index, head) in heads.enumerated() { variables["b\(index)"] = head }
        for (index, number) in numbers.enumerated() { variables["n\(index)"] = number }
        let names = heads.indices.map { ", $b\($0): String!" }.joined() + numbers.indices.map { ", $n\($0): Int!" }.joined()
        let fields = heads.indices.map {
            "b\($0): pullRequests(headRefName: $b\($0), states: [OPEN, MERGED], first: 2, \(Self.newestFirst)) { pageInfo { hasNextPage } nodes { ...Row } }"
        } + numbers.indices.map { "n\($0): pullRequest(number: $n\($0)) { ...Row }" }
        let answer = try await graphQL("""
        query BranchPullRequests($owner: String!, $name: String!\(names)) {
          viewer { login name }
          repository(owner: $owner, name: $name) {
            \(fields.joined(separator: "\n    "))
          }
        }
        \(Self.pullRequestFields)
        """, variables: variables, as: BranchData.self)
        guard let found = answer.data.repository else { throw answer.problem }
        let viewer = answer.data.viewer.person
        var seen: Set<Int> = []
        let pulls = found.sorted { $0.key < $1.key }.flatMap { $0.value?.pulls ?? [] }
            .map { $0.pullRequest(viewer: viewer, absentRollupIsEmpty: !answer.errors.refuseChecks) }
            .filter { seen.insert($0.number).inserted }
        // Hundreds of forks may have a branch with that name ("patch-1"), and this goes by the name only.
        let cutOff = Set(heads.indices.filter { found["b\($0)"]??.isCutOff == true }.map { heads[$0] })
        let rest = branches.filter { branch in cutOff.contains(branch.name) && !pulls.contains { branch.belongs(to: $0, home: repository) } }
        let further = await withTaskGroup(of: Int?.self) { group in
            for branch in rest { group.addTask { try? await self.number(ofPullRequestFrom: branch, in: repository) } }
            return await group.reduce(into: Set<Int>()) { numbers, number in if let number { numbers.insert(number) } }
        }
        return further.isEmpty ? pulls : try await pulls + pullRequests(of: repository, from: [], numbers: further.subtracting(seen).sorted())
    }

    /// The pull request a branch belongs to, looked for by whose branch it is, which only the REST API can.
    private func number(ofPullRequestFrom branch: HeadBranch, in repository: String) async throws -> Int? {
        struct Reply: Decodable {
            struct Head: Decodable {
                struct Repository: Decodable { var full_name: String }
                var sha: String
                var repo: Repository?
            }
            var number: Int
            var state: String
            var merged_at: String?
            var head: Head
        }
        guard let owner = Self.split(branch.repository)?.owner else { return nil }
        let size = 30
        for page in 1... {
            let data = try await request("GET", "repos/\(repository)/pulls", query: [
                .init(name: "head", value: "\(owner):\(branch.name)"), .init(name: "state", value: "all"), .init(name: "sort", value: "created"),
                .init(name: "direction", value: "desc"), .init(name: "per_page", value: "\(size)"), .init(name: "page", value: "\(page)"),
            ])
            guard let all = try? JSONDecoder().decode([Reply].self, from: data) else { throw HostingProblem.unreadable }
            // (The owner may have two repositories of this family. One that's gone since isn't named.)
            let theirs = all.filter { $0.head.repo.map { $0.full_name.caseInsensitiveCompare(branch.repository) == .orderedSame } ?? true }
            if let found = theirs.first(where: { $0.state == "open" }) ?? theirs.first(where: { $0.merged_at != nil && $0.head.sha == branch.commit }) { return found.number }
            if all.count < size { break }
        }
        return nil
    }

    private func searchYours(_ repository: String?) async -> YourPullRequests? {
        guard let repository else { return nil }
        return try? await yours(in: repository)
    }

    /// How many of each the search reads. (Some reviewers have hundreds waiting: reading them all would take half a minute.)
    static let searchPage = 30

    /// Open ones of yours, and the ones that wait on your review, your teams' included.
    private func yours(in repository: String) async throws -> YourPullRequests {
        let answer = try await graphQL("""
        query YourPullRequests($yours: String!, $waiting: String!, $count: Int!) {
          viewer { login name }
          yours: search(type: ISSUE, query: $yours, first: $count) { issueCount nodes { ...Row } }
          waiting: search(type: ISSUE, query: $waiting, first: $count) { issueCount nodes { ...Row } }
        }
        \(Self.pullRequestFields)
        """, variables: [
            "yours": "repo:\(repository) is:pr is:open author:@me sort:updated-desc",
            "waiting": "repo:\(repository) is:pr is:open review-requested:@me sort:updated-desc",
            "count": Self.searchPage,
        ], as: SearchData.self)
        let viewer = answer.data.viewer.person
        func items(_ found: SearchData.Found) -> [PullRequest] {
            (found.nodes ?? []).compactMap { $0?.pullRequest(viewer: viewer, absentRollupIsEmpty: !answer.errors.refuseChecks) }
        }
        let found = answer.data
        // (One that can't be read isn't one that's missing.)
        func total(_ found: SearchData.Found, _ read: Int) -> Int { (found.nodes ?? []).count < Self.searchPage ? read : found.issueCount ?? read }
        let yours = items(found.yours), waiting = items(found.waiting)
        return YourPullRequests(yours: yours, waiting: waiting, yoursTotal: total(found.yours, yours.count), waitingTotal: total(found.waiting, waiting.count))
    }

    static func split(_ repository: String) -> (owner: String, name: String)? {
        let parts = repository.split(separator: "/").map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }
}

// MARK: - GitHub's answers

extension [GraphQLError] {
    /// The token can't read checks (a fine-grained one never can in a private repository): empty then says nothing.
    var refuseChecks: Bool { contains { $0.path.contains("statusCheckRollup") } }
    /// The list of them (`checks:` in a page's questions) isn't all of it, for that reason or another.
    var missChecks: Bool { refuseChecks || contains { $0.path.contains("checks") } }
}

/// `nodes`: what can't be read is `null` in there.
struct GraphQLNodes<T: Decodable>: Decodable {
    var nodes: [T?]?
    var values: [T] { nodes?.compactMap(\.self) ?? [] }
}

struct GraphQLPerson: Decodable {
    var login: String?
    var name: String?
    var person: HostingPerson { HostingPerson(login: login ?? "ghost", name: name) }
}

private struct ListData: Decodable {
    struct Repository: Decodable {
        struct Branch: Decodable { var name: String }
        struct Count: Decodable { var totalCount: Int }
        var nameWithOwner: String
        var defaultBranchRef: Branch?
        var open: Connection
        var closed: Count
    }
    var viewer: GraphQLPerson
    var repository: Repository?
}

private struct PageData: Decodable {
    struct Repository: Decodable { var pullRequests: Connection }
    var viewer: GraphQLPerson
    var repository: Repository?
}

private struct BranchData: Decodable {
    /// A list of them, or one.
    struct Found: Decodable {
        var pulls: [GraphQLPullRequest]
        /// There are more of the list.
        var isCutOff = false

        init(from decoder: any Decoder) throws {
            enum Key: CodingKey { case nodes, pageInfo }
            let values = try decoder.container(keyedBy: Key.self)
            if values.contains(.nodes) {
                pulls = try GraphQLNodes<GraphQLPullRequest>(from: decoder).values
                isCutOff = try values.decodeIfPresent(GraphQLPageInfo.self, forKey: .pageInfo)?.hasNextPage ?? false
            } else {
                pulls = [try GraphQLPullRequest(from: decoder)]
            }
        }
    }
    var viewer: GraphQLPerson
    var repository: [String: Found?]?
}

private struct SearchData: Decodable {
    struct Found: Decodable {
        var issueCount: Int?
        var nodes: [GraphQLPullRequest?]?
    }
    var viewer: GraphQLPerson
    var yours: Found
    var waiting: Found
}

private struct Connection: Decodable {
    struct PageInfo: Decodable {
        var hasNextPage: Bool
        var endCursor: String?
    }
    var totalCount: Int
    var pageInfo: PageInfo
    var nodes: [GraphQLPullRequest?]?

    func page(viewer: HostingPerson, errors: [GraphQLError]) -> PullRequestPage {
        PullRequestPage(items: (nodes ?? []).compactMap { $0?.pullRequest(viewer: viewer, absentRollupIsEmpty: !errors.refuseChecks) },
                        total: totalCount, next: pageInfo.hasNextPage ? pageInfo.endCursor : nil)
    }
}

/// The fragment `Row`.
struct GraphQLPullRequest: Decodable {
    struct Request: Decodable {
        struct Reviewer: Decodable {
            var kind: String
            var login: String?
            var name: String?
            enum CodingKeys: String, CodingKey { case kind = "__typename", login, name }
        }
        var requestedReviewer: Reviewer?
    }
    struct Review: Decodable {
        var state: String
        var author: GraphQLPerson?
    }
    struct Repository: Decodable { var nameWithOwner: String }
    struct Rollup: Decodable {
        struct Contexts: Decodable {
            struct Count: Decodable {
                var state: String
                var count: Int
            }
            var checkRunCountsByState: [Count]?
            var statusContextCountsByState: [Count]?
        }
        var contexts: Contexts?
    }

    var number: Int
    var title: String
    var url: URL
    var state: String
    var isDraft: Bool
    var createdAt: Date
    var updatedAt: Date
    var closedAt: Date?
    var mergedAt: Date?
    var author: GraphQLPerson?
    var viewerDidAuthor: Bool
    var isCrossRepository: Bool
    var headRefName: String
    var headRefOid: String
    var baseRefName: String
    var headRepositoryOwner: GraphQLPerson?
    var headRepository: Repository?
    var reviewDecision: String?
    var reviewRequests: GraphQLNodes<Request>?
    var latestReviews: GraphQLNodes<Review>?
    var latestOpinionatedReviews: GraphQLNodes<Review>?
    var statusCheckRollup: Rollup?

    func pullRequest(viewer: HostingPerson, absentRollupIsEmpty: Bool) -> PullRequest {
        let author = author?.person ?? .ghost
        let state: PullRequest.State = switch self.state {
        case "MERGED": .merged
        case "CLOSED": .closed
        default: .open
        }
        // Who is asked, by name. A team, or one the token can't see, has no login.
        let asked = (reviewRequests?.values ?? []).compactMap(\.requestedReviewer).filter { $0.login != nil }
            .map { HostingPerson(login: $0.login ?? "", name: $0.name) }
        let asksTeam = (reviewRequests?.values ?? []).contains { $0.requestedReviewer?.login == nil }
        let opinions = (latestOpinionatedReviews?.values ?? []).filter { $0.state == "APPROVED" || $0.state == "CHANGES_REQUESTED" }
        // Someone asked again waits again, whatever they said before. A person's comments after their approval leave it.
        // The author's own answers to a review count as reviews on GitHub, and aren't one.
        var reviewers = asked.map { PullRequest.Reviewer(person: $0, verdict: .requested) }
        func add(_ review: Review, _ verdict: PullRequest.Reviewer.Verdict) {
            guard let person = review.author?.person, person.login != author.login,
                  !reviewers.contains(where: { $0.person.login == person.login }) else { return }
            reviewers.append(PullRequest.Reviewer(person: person, verdict: verdict))
        }
        for review in opinions { add(review, review.state == "APPROVED" ? .approved : .changesRequested) }
        for review in latestReviews?.values ?? [] where review.state == "COMMENTED" { add(review, .commented) }

        let review: ReviewSummary = if state == .open, asked.contains(where: { $0.login.caseInsensitiveCompare(viewer.login) == .orderedSame }) {
            .waitingOnYou
        } else if opinions.contains(where: { $0.state == "CHANGES_REQUESTED" }) {
            .changesRequested
        } else if state == .open, reviewDecision == "REVIEW_REQUIRED" {
            // Approved once where the branch's rules want two isn't approved yet.
            .waitingForReview
        } else if opinions.contains(where: { $0.state == "APPROVED" }) {
            .approved
        } else if state == .open, asksTeam || !asked.isEmpty {
            .waitingForReview
        } else if reviewers.contains(where: { $0.verdict == .commented }) {
            .commented
        } else {
            .noReviews
        }

        return PullRequest(
            number: number, title: title, page: url, state: state, isDraft: isDraft, created: createdAt, updated: updatedAt,
            ended: mergedAt ?? closedAt, author: author, isYours: viewerDidAuthor, isFromFork: isCrossRepository,
            headBranch: headRefName, headOwner: headRepositoryOwner?.login, headRepository: headRepository?.nameWithOwner, headCommit: headRefOid, baseBranch: baseRefName,
            checks: checks(absentRollupIsEmpty: absentRollupIsEmpty), reviewers: reviewers, review: review, asksTeam: asksTeam)
    }

    private func checks(absentRollupIsEmpty: Bool) -> ChecksSummary? {
        guard let rollup = statusCheckRollup else {
            // No checks on this commit, or none this token may see.
            return absentRollupIsEmpty ? ChecksSummary() : nil
        }
        guard let contexts = rollup.contexts, contexts.checkRunCountsByState != nil || contexts.statusContextCountsByState != nil else { return nil }
        var summary = ChecksSummary()
        for entry in (contexts.checkRunCountsByState ?? []) + (contexts.statusContextCountsByState ?? []) {
            switch entry.state {
            case "SUCCESS": summary.passed += entry.count
            case "FAILURE", "ERROR", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED", "CANCELLED": summary.failed += entry.count
            case "NEUTRAL", "SKIPPED", "STALE": break
            default: summary.pending += entry.count
            }
        }
        return summary
    }
}
