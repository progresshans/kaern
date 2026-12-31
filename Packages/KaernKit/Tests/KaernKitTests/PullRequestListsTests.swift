import Foundation
import Testing
@testable import KaernKit

@Suite("Overlapping pull request reads", .hangGuard)
struct PullRequestListsTests {
    private static func item(_ number: Int, closed: Bool = false, waiting: Bool = false) -> PullRequest {
        PullRequest(number: number, title: "PR \(number)", page: URL(string: "https://github.com/a/b/pull/\(number)")!,
                    state: closed ? .closed : .open, isDraft: false, created: .distantPast, updated: .distantPast,
                    author: HostingPerson(login: "a"), isYours: false, isFromFork: false, headBranch: "topic",
                    headCommit: "abc", baseBranch: "main", checks: nil, reviewers: [],
                    review: waiting ? .waitingOnYou : .approved, asksTeam: false)
    }

    private static func list(next: String? = "next") -> PullRequestList {
        PullRequestList(repository: "a/b", viewer: HostingPerson(login: "you"),
                        open: .init(items: [item(3, waiting: true)], total: 2, next: next),
                        closedTotal: 1, beyond: [item(2)])
    }

    @Test func aLateFirstClosedPageCannotResurrectAReopenedPR() throws {
        var pages = PullRequestLists()
        pages.replace(with: Self.list())
        let first = try #require(pages.request(closed: true))
        let fresh = PullRequestPage(items: [Self.item(1, closed: true)], total: 2, next: "more")
        pages.replace(with: Self.list(), closed: fresh)
        #expect(pages.disposition(of: first) == .superseded)
        pages.append(.init(items: [Self.item(3, closed: true)], total: 1), for: first)
        #expect(pages.closed == fresh)
        #expect(pages.pullRequest(3)?.isOpen == true)
    }

    @Test func aRefreshOfOnlyOpenPRsKeepsAnIndependentClosedRead() throws {
        var pages = PullRequestLists()
        pages.replace(with: Self.list())
        let first = try #require(pages.request(closed: true))
        pages.replace(with: Self.list(), keepingClosed: true)
        #expect(pages.disposition(of: first) == .current)
        pages.append(.init(items: [Self.item(1, closed: true)], total: 1), for: first)
        #expect(pages.closed?.items.map(\.number) == [1])
        #expect(pages.request(closed: true) == nil)
    }

    @Test func aClosedPageArrivingFirstIsRevalidatedWhenMembershipChanges() throws {
        var pages = PullRequestLists()
        let old = Self.list()
        pages.replace(with: old)
        pages.append(.init(items: [Self.item(1, closed: true)], total: 1), for: try #require(pages.request(closed: true)))
        var fresh = old
        fresh.open.items = [Self.item(1)]
        pages.replace(with: fresh, keepingClosed: true)
        #expect(pages.closed == nil && pages.pullRequest(1)?.isOpen == true)
        let requested = try #require(pages.request(closed: true))
        fresh.closedTotal = 2
        pages.replace(with: fresh, keepingClosed: true)
        #expect(pages.disposition(of: requested) == .retry)
        pages.append(.init(items: [Self.item(1, closed: true)], total: 1), for: requested)
        #expect(pages.closed == nil)
    }

    @Test func aConfirmedReviewUpdatesOnlyTheSameViewersCachedRowAndKeepsTheListsAge() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = PullRequestCache(folder: folder)
        let source = GitHubRepositoryName(host: "github.com", owner: "a", name: "b")
        let list = Self.list()
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        for viewer in ["you", "other"] { cache.store(list, readAt: stamp, for: source, login: viewer) }
        let description = HostingComment(id: "pr", author: list.viewer, created: stamp, markdown: "", html: "")
        let approved = PullRequestDetails(pull: Self.item(3), repository: "a/b", viewer: list.viewer, description: description, baseCommit: "def")
        cache.store(approved, readAt: stamp.addingTimeInterval(-5), for: source, login: "you")
        #expect(cache.list(for: source, login: "you")?.value == list)
        cache.store(approved, readAt: stamp.addingTimeInterval(10), for: source, login: "you")
        let saved = try #require(cache.list(for: source, login: "you"))
        #expect(saved.value.open.items == [approved.pull] && saved.readAt == stamp)
        #expect(saved.value.beyond == list.beyond && saved.value.open.next == list.open.next)
        #expect(cache.list(for: source, login: "other")?.value == list)
    }

    @Test(arguments: ["next", "changed"])
    func anOlderPageCannotAppendToAReplacementEvenAtTheSameCursor(_ newCursor: String) throws {
        var pages = PullRequestLists()
        pages.replace(with: Self.list())
        let request = try #require(pages.request(closed: false))
        pages.replace(with: Self.list(next: newCursor))
        #expect(pages.disposition(of: request) == .retry)
        pages.append(.init(items: [Self.item(1)], total: 2), for: request)
        #expect(pages.list?.open.items.map(\.number) == [3])
        let fresh = try #require(pages.request(closed: false))
        #expect(fresh.cursor == newCursor)
        pages.append(.init(items: [Self.item(2)], total: 2), for: fresh)
        #expect(pages.list?.open.items.map(\.number) == [3, 2])
        #expect(pages.list?.beyond.isEmpty == true)
        #expect(pages.disposition(of: request) == .superseded)
    }

    @Test func anUpdatedRowIsNewerThanAnEarlierRefreshOrPage() throws {
        var list = Self.list()
        list.waitingTotal = 50
        var pages = PullRequestLists()
        pages.replace(with: list)
        let request = try #require(pages.request(closed: false))
        let revision = pages.revision
        #expect(pages.notice(Self.item(3)) == .updated)
        #expect(pages.revision != revision)
        #expect(pages.list?.waitingTotal == 49)
        let updated = pages.revision
        #expect(pages.notice(Self.item(3)) == .unchanged)
        #expect(pages.revision == updated)
        #expect(pages.disposition(of: request) == .retry)
        pages.append(.init(items: [Self.item(3, waiting: true), Self.item(2)], total: 2), for: request)
        #expect(pages.pullRequest(3)?.review == .approved)
        #expect(pages.notice(Self.item(2, closed: true)) == .moved)
        #expect(pages.revision != updated)
        pages.replace(with: nil)
        #expect(pages.disposition(of: request) == .superseded)
        #expect(pages.pullRequest(3) == nil && pages.closed == nil)
    }

    @Test func anOlderDetailCannotUndoANewerList() throws {
        var list = Self.list()
        list.open.items[0].updated = .now
        var pages = PullRequestLists()
        pages.replace(with: list)
        #expect(pages.notice(Self.item(3)) == .unchanged)
        #expect(pages.list == list)
    }
}
