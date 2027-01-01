import Foundation

/// The open and closed pages shown together. A refresh replaces pages, Load More extends one and a detail page can
/// change a row while either request is running. Cursors alone aren't versions (the first cursor is always nil).
public struct PullRequestLists: Sendable {
    public private(set) var list: PullRequestList?
    public private(set) var closed: PullRequestPage?

    /// A full read is valid only until the next change from a detail page.
    public private(set) var revision = 0
    private var openEdition = 0
    private var closedEdition = 0

    public init() {}

    public func pullRequest(_ number: Int) -> PullRequest? {
        list?.open.items.first { $0.number == number } ?? list?.beyond.first { $0.number == number }
            ?? closed?.items.first { $0.number == number }
    }

    public enum Change { case unchanged, updated, moved }

    /// Updating the same row in a detail page must invalidate any earlier list answer before it reaches the cache, too.
    public mutating func notice(_ item: PullRequest) -> Change {
        guard let known = pullRequest(item.number), item.updated >= known.updated else { return .unchanged }
        let item = item.knowing(known)
        guard known != item else { return .unchanged }
        revision += 1
        guard known.state == item.state else { return .moved }
        if let at = list?.open.items.firstIndex(where: { $0.number == item.number }) { list?.open.items[at] = item }
        if let at = list?.beyond.firstIndex(where: { $0.number == item.number }) { list?.beyond[at] = item }
        if let at = closed?.items.firstIndex(where: { $0.number == item.number }) { closed?.items[at] = item }
        if let total = list?.waitingTotal, known.waitsOnYou != item.waitsOnYou {
            list?.waitingTotal = max(0, total + (item.waitsOnYou ? 1 : -1))
        }
        return .updated
    }

    /// Keep an independent Closed read when the user chose Closed during an open-only refresh.
    public mutating func replace(with list: PullRequestList?, closed: PullRequestPage? = nil, keepingClosed: Bool = false) {
        openEdition += 1
        let countsChanged = self.list?.closedTotal != list?.closedTotal
        self.list = list
        if !keepingClosed || list == nil || closed != nil || countsChanged {
            closedEdition += 1
            self.closed = closed
        }
        // The independently read page may have arrived first. Even if the total is unchanged, a closed PR
        // can just have replaced one that reopened. Ask for that page again with its new membership.
        if removeReopened(), keepingClosed {
            self.closed = nil
            closedEdition += 1
        }
    }

    public struct Request: Sendable {
        public let closed: Bool
        public let cursor: String?
        fileprivate let count: Int
        fileprivate let edition: Int
        fileprivate let revision: Int
    }

    /// The first open page is always obtained by a full refresh.
    public func request(closed isClosed: Bool) -> Request? {
        guard let list else { return nil }
        let page = isClosed ? closed : list.open
        guard page == nil || page?.next != nil else { return nil }
        return Request(closed: isClosed, cursor: page?.next, count: page?.items.count ?? 0,
                       edition: isClosed ? closedEdition : openEdition, revision: revision)
    }

    public enum Disposition { case current, superseded, retry }

    /// Check both successes and failures. An older response must not restore the old rows or a stale error.
    /// When a refresh left a Load More request unsatisfied, ask with the current cursor.
    public func disposition(of request: Request) -> Disposition {
        guard let current = self.request(closed: request.closed) else { return .superseded }
        guard current.count <= request.count, request.cursor != nil || current.cursor == nil else { return .superseded }
        if current.edition != request.edition || current.revision != request.revision || current.cursor != request.cursor { return .retry }
        return .current
    }

    /// True if a change of membership warrants a new full read. Do not show a PR in both lists meanwhile.
    @discardableResult
    public mutating func append(_ page: PullRequestPage, for request: Request) -> Bool {
        guard disposition(of: request) == .current else { return false }
        if request.closed {
            closed = closed?.appending(page) ?? page
        } else {
            list = list?.appending(page)
        }
        return removeReopened()
    }

    private mutating func removeReopened() -> Bool {
        guard let list, let count = closed?.items.count, count > 0 else { return false }
        let open = Set(list.open.items.map(\.number) + list.beyond.map(\.number))
        closed?.items.removeAll { open.contains($0.number) }
        return closed?.items.count != count
    }
}
