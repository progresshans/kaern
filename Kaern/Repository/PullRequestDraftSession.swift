import Foundation
import KaernKit

/// One live editor per draft file. It can outlive a tab while a send finishes. A newly opened page observes the
/// same words and pending operations. Only focus, folding and the choice of open boxes belong to a page.
@MainActor @Observable
final class PullRequestDraftSession {
    enum Box: Hashable {
        case comment
        case reply(String)
        case edit(String)
        case lines(UUID)
        case review
    }

    let file: URL
    @ObservationIgnored private let pages = NSHashTable<OpenPullRequest>.weakObjects()
    @ObservationIgnored private var loading = true
    @ObservationIgnored private(set) lazy var comment = written("")
    @ObservationIgnored private(set) lazy var reviewWords = written("")
    @ObservationIgnored var hasWordsOf: String?
    var decision = ReviewDecision.comment {
        didSet { if decision != oldValue { save() } }
    }
    var replies: [String: WrittenText] = [:] { didSet { save() } }
    var edits: [String: WrittenText] = [:] { didSet { save() } }
    private(set) var lineTexts: [UUID: WrittenText] = [:]
    var lines: [PullRequestDraft.OnLines] = [] {
        didSet {
            save()
            for page in pages.allObjects where !page.isClosed { page.updateLinePlaces() }
        }
    }

    init(file: URL, draft: PullRequestDraft) {
        self.file = file
        comment.text = draft.comment
        reviewWords.text = draft.review
        decision = draft.decision
        replies = draft.replies.mapValues(written)
        edits = draft.edits.mapValues(written)
        for line in draft.lines where !line.text.isBlank && lineTexts[line.id] == nil {
            lineTexts[line.id] = written(line.text)
            lines.append(line)
        }
        loading = false
    }

    func attach(_ page: OpenPullRequest) { pages.add(page) }

    func written(_ text: String) -> WrittenText {
        WrittenText(text) { [weak self] in self?.save() }
    }

    private func save() {
        if !loading { PullRequestDraftStore.keep(self) }
    }

    var snapshot: PullRequestDraft {
        let saved = lines.compactMap { line -> PullRequestDraft.OnLines? in
            guard let words = lineTexts[line.id], !words.isBlank else { return nil }
            var line = line
            line.text = words.text
            return line
        }
        // Discard clears the box immediately. Keep its backup durable until GitHub confirms or a new draft replaces it.
        let backup = recoverableReview
        return PullRequestDraft(comment: comment.text, replies: replies.mapValues(\.text), edits: edits.mapValues(\.text),
                                lines: saved, review: backup?.words ?? reviewWords.text, decision: backup?.decision ?? decision)
    }

    @discardableResult
    func begin(_ line: PullRequestDraft.OnLines, text: String) -> UUID {
        lineTexts[line.id] = written(text)
        lines.append(line)
        return line.id
    }

    func dropLines(_ id: UUID) {
        for page in pages.allObjects where page.composing == id { page.composing = nil }
        lines.removeAll { $0.id == id }
        lineTexts[id] = nil
    }

    func removeEmptyLines() {
        for line in lines where lineTexts[line.id]?.isBlank != false {
            if !pages.allObjects.contains(where: { !$0.isClosed && $0.composing == line.id }) { dropLines(line.id) }
        }
    }

    // MARK: Sending

    /// These operations reserve their boxes across visits. Changes such as reactions have their own queue on the page.
    enum Action: Hashable {
        case text(Box)
        case delete(String)
        case discard

        var changesReview: Bool {
            switch self {
            case .text(.comment): false
            default: true
            }
        }

        var name: String {
            switch self {
            case .text(.comment): "comment"
            case .text(.review): "review"
            case .text(.reply(let id)): "reply:" + id
            case .text(.edit(let id)): "edit:" + id
            case .text(.lines(let id)): "lines:" + id.uuidString
            case .delete(let id): "delete:" + id
            case .discard: "discard"
            }
        }
    }

    struct Delivery {
        let action: Action
        let version: WrittenText.Submission?
        let login: String
        let review: String?
        let known: Set<String>
        let decision: ReviewDecision
    }

    private(set) var sending: Set<Action> = []
    @ObservationIgnored private var uncertain: [Action: Delivery] = [:]
    private struct DiscardedReview {
        let words: String
        let decision: ReviewDecision
        let cleared: WrittenText.Submission
    }
    @ObservationIgnored private var discarding: DiscardedReview?

    private var recoverableReview: DiscardedReview? {
        guard let discarding, reviewWords.matches(discarding.cleared), decision == .comment else { return nil }
        return discarding
    }

    var isEndingReview: Bool { sending.contains(.text(.review)) || sending.contains(.discard) }
    var canEndReview: Bool { !sending.contains(where: \.changesReview) }

    func start(_ action: Action, as login: String, on details: PullRequestDetails) -> Delivery? {
        guard !sending.contains(action) else { return nil }
        if action == .discard || action == .text(.review) {
            guard canEndReview else { return nil }
        } else if action.changesReview && isEndingReview {
            return nil
        }
        let editor: WrittenText?
        let known: Set<String>
        switch action {
        case .text(.comment), .text(.review):
            editor = action == .text(.comment) ? comment : reviewWords
            known = Set(details.timeline.map(\.id))
        case .text(.reply(let id)):
            editor = replies[id]
            known = Set(details.threads.first { $0.id == id }?.comments.map(\.id) ?? [])
        case .text(.lines(let id)):
            editor = lineTexts[id]
            known = Set(details.threads.compactMap { $0.comments.first?.id })
        case .text(.edit(let id)), .delete(let id):
            guard !sending.contains(.text(.edit(id))), !sending.contains(.delete(id)) else { return nil }
            editor = edits[id]
            known = []
        case .discard:
            let words = reviewWords.text, kind = decision
            reviewWords.text = ""
            decision = .comment
            discarding = DiscardedReview(words: words, decision: kind, cleared: reviewWords.submission)
            editor = nil
            known = []
        }
        sending.insert(action)
        uncertain[action] = nil
        return Delivery(action: action, version: editor?.submission, login: login, review: details.pendingReview?.id,
                        known: known, decision: decision)
    }

    enum Outcome { case succeeded, failed, lostAnswer }

    func finish(_ delivery: Delivery, from sender: OpenPullRequest, _ outcome: Outcome) {
        sending.remove(delivery.action)
        if delivery.action == .discard {
            if outcome != .succeeded, let backup = recoverableReview {
                reviewWords.text = backup.words
                decision = backup.decision
            }
            discarding = nil
            save()
        } else if outcome == .succeeded {
            acknowledge(delivery)
        } else if outcome == .lostAnswer, case .text = delivery.action {
            uncertain[delivery.action] = delivery
        }
        // In particular, a tab that was closed and reopened has a different OpenPullRequest.
        guard outcome != .failed else { return }
        for page in pages.allObjects where page !== sender && !page.isClosed && (page.login == nil || page.login == delivery.login) {
            page.writtenElsewhere()
        }
    }

    private func acknowledge(_ delivery: Delivery) {
        guard let sent = delivery.version else { return }
        switch delivery.action {
        case .text(.comment): comment.acknowledge(sent)
        case .text(.reply(let thread)):
            if replies[thread]?.acknowledge(sent) == true {
                replies[thread] = nil
                for page in pages.allObjects where page.replyingTo == thread { page.replyingTo = nil }
            }
        case .text(.edit(let id)), .delete(let id):
            if edits[id]?.matches(sent) == true { edits[id] = nil }
        case .text(.lines(let id)):
            if lineTexts[id]?.matches(sent) == true { dropLines(id) }
        case .text(.review):
            if reviewWords.acknowledge(sent), decision == delivery.decision { decision = .comment }
        case .discard: break
        }
    }

    /// A later read can confirm a lost mutation response. Match the account, destination and text, then apply exactly
    /// the same version check as for a normal response. A verification failure never gets here.
    func reconcile(_ details: PullRequestDetails, as login: String, isBehind: (PullRequestDraft.OnLines) -> Bool) {
        for (action, delivery) in uncertain where delivery.login == login {
            uncertain[action] = nil
            guard let sent = delivery.version else { continue }
            func matches(_ comment: HostingComment) -> Bool {
                comment.isYours && !delivery.known.contains(comment.id) && comment.markdown.asSent == sent.text
            }
            let found: Bool
            switch action {
            case .text(.comment):
                found = details.timeline.contains { if case .comment(let c) = $0.kind { matches(c) } else { false } }
            case .text(.review):
                found = details.timeline.contains {
                    guard case .review(let c, _) = $0.kind, matches(c) else { return false }
                    return delivery.review.map { $0 == c.id } ?? !sent.text.isEmpty
                }
            case .text(.reply(let id)):
                found = details.threads.contains { $0.id == id && $0.comments.contains(where: matches) }
            case .text(.lines(let id)):
                guard let draft = lines.first(where: { $0.id == id }) else { continue }
                found = details.threads.contains { thread in
                    guard thread.path == draft.path, thread.comments.first.map(matches) == true else { return false }
                    if thread.isOnFile { return draft.line == nil || isBehind(draft) }
                    return thread.side == draft.side && draft.line != nil && (thread.line == draft.line || thread.originalLine == draft.line)
                }
            default: found = false
            }
            if found { acknowledge(delivery) }
        }
    }
}
