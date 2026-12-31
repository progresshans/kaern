import Foundation

extension PullRequestDetails {
    /// What submitting or discarding would affect. The summary on the server is distinct from the new words in the editor.
    public struct ReviewSnapshot: Equatable, Sendable {
        let pullRequest: String
        let head: String
        let pending: PendingReview?
        let comments: [String: String]
    }

    public var reviewSnapshot: ReviewSnapshot? {
        guard isReviewComplete else { return nil }
        var comments: [String: String] = [:]
        for thread in threads {
            for comment in thread.comments where comment.isPending {
                guard comments.updateValue(comment.markdown, forKey: comment.id) == nil else { return nil }
            }
        }
        return ReviewSnapshot(pullRequest: description.id, head: pull.headCommit, pending: pendingReview, comments: comments)
    }
}

/// The check did not finish or found a different review. No write was attempted, even if the reason is a lost connection.
public struct ReviewCheckFailure: Error, Sendable, Equatable {
    public let problem: HostingProblem

    public init(problem: HostingProblem) { self.problem = problem }

    static let changed = HostingProblem.failed("The review changed on GitHub. Check its comments again")
}

extension GitHubClient {
    /// GitHub takes a review ID, not the comments displayed by the app. Always compare the entire set at the point of use.
    /// A new review uses addPullRequestReview with the chosen commit. It cannot submit an existing review.
    func verifyPendingReview(_ expected: PullRequestDetails.ReviewSnapshot) async throws {
        guard let review = expected.pending else { return }
        do {
            var remaining = expected.comments
            var cursor: String?
            repeat {
                var variables = ["review": review.id]
                variables["after"] = cursor
                let reply = try await graphQL(Self.verifyReviewQuery, variables: variables, as: ReviewData.self)
                guard reply.errors.isEmpty else { throw reply.problem }
                guard let current = reply.data.node, current.id == review.id, current.state == "PENDING",
                      current.pullRequest.id == expected.pullRequest, current.pullRequest.headRefOid == expected.head,
                      current.body == review.text, current.comments.totalCount == expected.comments.count else {
                    throw ReviewCheckFailure.changed
                }
                // Order is immaterial. Duplicates, unknown IDs and edits (even with the same count) all invalidate the review.
                for comment in current.comments.nodes {
                    guard remaining.removeValue(forKey: comment.id) == comment.body else { throw ReviewCheckFailure.changed }
                }
                cursor = try current.comments.pageInfo.cursor(after: cursor)
                if cursor != nil, current.comments.nodes.isEmpty || remaining.isEmpty { throw HostingProblem.unreadable }
            } while cursor != nil
            guard remaining.isEmpty else { throw ReviewCheckFailure.changed }
            try Task.checkCancellation()
        } catch let problem as HostingProblem {
            throw ReviewCheckFailure(problem: problem)
        }
    }

    static let verifyReviewQuery = """
    query VerifyPendingReview($review: ID!, $after: String) {
      node(id: $review) { ... on PullRequestReview {
        id state body pullRequest { id headRefOid }
        comments(first: 100, after: $after) {
          totalCount nodes { id body } pageInfo { hasNextPage endCursor }
        }
      } }
    }
    """
}

private struct ReviewData: Decodable {
    struct Review: Decodable {
        struct Pull: Decodable { var id, headRefOid: String }
        struct Comments: Decodable {
            struct Comment: Decodable { var id, body: String }
            var totalCount: Int
            var nodes: [Comment]
            var pageInfo: GraphQLPageInfo
        }

        var id, state, body: String
        var pullRequest: Pull
        var comments: Comments
    }
    var node: Review?
}
