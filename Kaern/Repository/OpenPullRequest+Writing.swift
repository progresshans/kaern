import AppKit
import KaernKit

/// What you write on an open pull request. Every text is a draft until it's sent, which only you do; once it is, it shows at
/// once, and the page is read again.
extension OpenPullRequest {
    /// A box that takes a text.
    enum Box: Hashable {
        case comment
        /// An answer in a conversation.
        case reply(String)
        /// A comment that is being changed.
        case edit(String)
        /// A comment on lines or on a file.
        case lines(UUID)
        case review
    }

    /// Where a comment on lines that isn't sent goes in the changes: its box, or one row that leads back to it.
    struct LinePlace: Equatable, Identifiable {
        var id: UUID
        var side: ReviewThread.Side
        /// `nil`: at the top of its file, because it's about the file, or because its lines are an earlier commit's.
        var line: Int?
        var firstLine: Int?
        var isOpen: Bool
    }

    /// A text that was on its way when the connection broke.
    struct Unsure {
        var text: String
        /// The comments that were there then.
        var known: Set<String>
    }

    /// What is either on or off (a file that's viewed, a resolved conversation, a reaction): how GitHub has it, and how it was
    /// switched here, by names.
    struct Switches {
        var there: [String: Bool] = [:]
        var here: [String: Bool] = [:]

        mutating func set(_ names: [String], to isOn: Bool) {
            for name in names {
                if there[name] == nil { there[name] = !isOn }
                here[name] = isOn
            }
        }

        /// What GitHub has to be told next: one, or all that go the same way.
        func next(together: Bool) -> (names: [String], isOn: Bool)? {
            let rest = here.filter { there[$0.key] != $0.value }.sorted { $0.key < $1.key }
            guard let first = rest.first else { return nil }
            return (together ? rest.filter { $0.value == first.value }.map(\.key) : [first.key], first.value)
        }
    }

    // MARK: Drafts

    /// The page opens: with what was written on it before, and no box open but the ones with a text to change.
    func startWriting() {
        replyingTo = nil
        composing = nil
        wantsFocus = nil
        isReviewing = false
        isAsking = false
        people = nil
        let draft = PullRequestDraftStore.draft(number, of: source)
        comment.text = draft.comment
        reviewWords.text = draft.review
        decision = draft.decision
        replies = draft.replies.mapValues(written)
        edits = draft.edits.mapValues(written)
        lineTexts = Dictionary(uniqueKeysWithValues: draft.lines.map { ($0.id, written($0.text)) })
        lineDrafts = draft.lines.filter { !$0.text.isBlank }
    }

    func draftChanged() {
        PullRequestDraftStore.keep(number, of: source) { [self] in
            PullRequestDraft(comment: comment.text, replies: replies.mapValues(\.text), edits: edits.mapValues(\.text), lines: lineDrafts.map { line in
                var line = line
                line.text = lineTexts[line.id]?.text ?? ""
                return line
            }, review: reviewWords.text, decision: decision)
        }
    }

    private func written(_ text: String) -> WrittenText { WrittenText(text) { [weak self] in self?.draftChanged() } }

    /// The commit the lines that show are counted in. (The changes of a newer one may still be on their way.)
    private var shownCommit: String? { commit == nil ? changes?.head ?? details?.pull.headCommit : details?.pull.headCommit }

    /// It's about lines of an earlier commit that changed since, or aren't in the changes anymore. (The others go along with new
    /// commits.) GitHub takes a comment on those as a single one only: in a review it goes on the file.
    func isBehind(_ draft: PullRequestDraft.OnLines) -> Bool { draft.line != nil && draft.commit != shownCommit }

    func updateLinePlaces() {
        let places = Dictionary(grouping: lineDrafts, by: \.path).mapValues { drafts in
            drafts.map { LinePlace(id: $0.id, side: $0.side, line: isBehind($0) ? nil : $0.line, firstLine: $0.firstLine, isOpen: $0.id == composing) }
        }
        if places != linePlaces { linePlaces = places }
    }

    /// Why nothing can be sent now, as the boxes say it.
    var draftNote: String? {
        guard pulls?.isSignedIn == true else { return "Stays as a draft until you sign in again" }
        switch problem {
        case nil: return nil
        case .signInTurnedDown: return "Stays as a draft until you sign in again"
        case .limit(let until?): return "Stays as a draft until \(Formatters.time(until))"
        case .unreachable where !AutoFetcher.shared.isOnline: return "Stays as a draft until you’re back online"
        default: return "Stays as a draft until GitHub answers"
        }
    }

    /// Changes can go to GitHub.
    var canSend: Bool { details != nil && draftNote == nil }
    /// (A locked conversation is for the people who can write to the repository.)
    var canComment: Bool { details.map { !$0.isLocked || $0.access == .write } ?? false }
    /// Comments on lines are about all of the changes, not one commit's.
    var canCommentOnLines: Bool { canComment && commit == nil }
    /// Someone else's open one is there to be reviewed, and what you added to a review goes out with it.
    var canReview: Bool { isOpen && details != nil && (pull?.isYours == false || !pendingComments.isEmpty) }
    var canAskForReviews: Bool { isOpen && details.map { $0.access >= .triage } ?? false }

    /// The comments that go out with your review: conversations it begins, and answers in others'.
    var pendingComments: [(thread: ReviewThread, comment: HostingComment)] {
        (details?.threads ?? []).flatMap { thread in thread.comments.filter(\.isPending).map { (thread, $0) } }
    }

    // MARK: Sending

    /// Sends something. `what` it is as a failure says it: "post the comment". `text`: what would be sent twice if the answer
    /// got lost and it was sent again. `rereads`: the page is read again after. `request` goes out again until it `isDone`, and
    /// `failed` gets the last answer there was.
    private func send<Answer: Sendable>(_ key: String, _ what: @escaping @autoclosure @MainActor () -> String, text: String? = nil, rereads: Bool = true,
                                        _ request: @escaping @MainActor (GitHubClient) async throws -> Answer, isDone: @escaping @MainActor () -> Bool = { true },
                                        done: @escaping @MainActor (Answer) async -> Void, failed: @escaping @MainActor (Answer?) -> Void = { _ in }) {
        guard !sending.contains(key), canSend, let pulls else { return }
        sending.insert(key)
        changesUnderWay += 1
        let login = login, known = Set(details?.comments.map(\.id) ?? [])
        // It goes on when the page is left: what was sent is sent.
        Task {
            var answer: Answer?, failure: (any Error)?
            repeat {
                do { answer = try await pulls.ask(about: source, as: login, request) } catch { failure = error }
            } while failure == nil && !isDone()
            changesUnderWay -= 1
            changeCount += 1
            if let failure {
                let what = what()
                sending.remove(key)
                failed(answer)
                if let text, failure as? HostingProblem == .unreachable { unsure[key] = Unsure(text: text, known: known) }
                report((failure as? ReviewCheckFailure)?.problem ?? failure, what)
                if readsAfterChange { refresh() }
            } else if let answer {
                unsure[key] = nil
                await done(answer)
                sending.remove(key)
                if rereads || readsAfterChange { refresh() } else { keepOnDisk() }
            }
            readsAfterChange = false
        }
    }

    /// Sends what is on or off and shows so already: the switches of a `group`, one request after another (or the ones that go
    /// the same way `together`). One that's switched again while it's on its way goes out again after that, so GitHub ends up with
    /// what shows here, however fast the clicks come. `taken`: which of them GitHub did, and what was in the way of the others, when
    /// its answer may be about some only. When GitHub can't be told, `failed` gets its last answer and how it has them.
    private func sendSwitches<Answer: Sendable>(_ group: String, _ names: [String], _ isOn: Bool, together: Bool = false,
                                                what: @escaping @MainActor (_ names: [String], _ isOn: Bool) -> String,
                                                _ request: @escaping @MainActor (GitHubClient, _ names: [String], _ isOn: Bool) async throws -> Answer,
                                                taken: @escaping @MainActor (Answer) -> (names: [String], problem: HostingProblem?)? = { _ in nil },
                                                done: @escaping @MainActor (Answer) -> Void = { _ in },
                                                failed: @escaping @MainActor (Answer?, _ there: [String: Bool]) -> Void) {
        switches[group, default: Switches()].set(names, to: isOn)
        func next() -> (names: [String], isOn: Bool)? { switches[group]?.next(together: together) }
        func failure() -> String {
            let next = next() ?? (names, isOn)
            return what(next.names, next.isOn)
        }
        // (While one of the group is on its way this does nothing: that one goes on with these.)
        send(group, failure(), rereads: false) { [self] client -> Answer? in
            // Switched back before it went out: there's nothing to tell.
            guard let next = next() else { return nil }
            let answer = try await request(client, next.names, next.isOn), taken = taken(answer) ?? (next.names, nil)
            for name in taken.names { switches[group]?.there[name] = next.isOn }
            if let problem = taken.problem { throw problem }
            return answer
        } isDone: {
            next() == nil
        } done: { [self] answer in
            switches[group] = nil
            if let answer { done(answer) }
        } failed: { [self] answer in
            let there = switches.removeValue(forKey: group)?.there ?? [:]
            failed(answer ?? nil, there)
        }
    }

    func isSending(_ box: Box) -> Bool { sending.contains(Self.key(box)) }

    private static func key(_ box: Box) -> String {
        switch box {
        case .comment: "comment"
        case .reply(let thread): "reply:" + thread
        case .edit(let id): "edit:" + id
        case .lines(let id): "lines:" + id.uuidString
        case .review: "review"
        }
    }

    private func report(_ error: any Error, _ what: String) {
        guard let problem = error as? HostingProblem else { return }
        let usesBrowser = GitHubAccess.accounts(for: source).first { $0.login == login }?.usesBrowser == true
        let why: String
        switch problem {
        case .unreachable, .signInTurnedDown, .limit:
            // The page says why over the conversation, and the boxes that what's in them stays.
            self.problem = problem
            if case .limit(let until) = problem { pulls?.goOn(at: until) }
            toast("Couldn’t \(what)")
            return
        case .noPermission where usesBrowser:
            why = "This account may read the pull request, but not change it. Ask for write access to the repository."
            refresh()
        case .noPermission(let fineGrained):
            why = "The token saved for this account may read the pull request, but not change it." + (fineGrained
                ? " On GitHub, give it “Read and write” for pull requests (and for actions, to run checks again), or sign in with another one."
                : " Sign in with another one, or ask for write access to the repository.")
            refresh()
        case .notFound:
            why = "It isn’t on GitHub anymore. Someone may have deleted it."
            refresh()
        case .organizationApproval:
            why = usesBrowser ? "This organization hasn’t approved Kaern yet. You can ask its owners to: Settings › Accounts › Manage on GitHub…"
                : "This organization hasn’t approved the app your token is from. A personal access token works too."
        case .singleSignOn: why = "This organization wants your \(usesBrowser ? "sign-in" : "token") authorized for its single sign-on first."
        case .failed(let message):
            why = message.prefix(1).uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
            refresh()
        }
        pulls?.repository?.alert = RepositoryAlert(title: "Couldn’t \(what)", message: why)
    }

    /// The page as it is now, for the next time it opens. (What an account saw goes from the disk when it signs out.)
    private func keepOnDisk() {
        guard let details, let readAt, let login, GitHubAccess.accounts(for: source).contains(where: { $0.login == login }) else { return }
        PullRequestStore.store(details, readAt: readAt, for: source, login: login)
    }

    /// What was sent without an answer may be on GitHub after all: then its draft goes. It has to be in its own place there: the
    /// same words ("Done") may have been said somewhere else.
    func dropSentDrafts() {
        guard !unsure.isEmpty, let details else { return }
        for (key, sent) in unsure {
            unsure[key] = nil
            func isIt(_ comment: HostingComment) -> Bool { comment.isYours && !sent.known.contains(comment.id) && comment.markdown.asSent == sent.text }
            let isComment = details.timeline.contains { if case .comment(let there) = $0.kind { isIt(there) } else { false } }
            let isReview = details.timeline.contains { if case .review(let words, _) = $0.kind { isIt(words) } else { false } }
            if key == Self.key(.comment), isComment, let rest = comment.text.added(after: sent.text) { comment.text = rest }
            if key == Self.key(.review), isReview, reviewWords.text.asSent == sent.text { reviewWords.text = "" }
            for (thread, reply) in replies where key == Self.key(.reply(thread)) {
                if details.threads.contains(where: { $0.id == thread && $0.comments.contains(where: isIt) }) { wasSent(sent.text, from: reply, to: thread) }
            }
            for line in lineDrafts where key == Self.key(.lines(line.id)) && lineTexts[line.id]?.text.asSent == sent.text {
                if details.threads.contains(where: { isOn($0, line) && $0.comments.first.map(isIt) == true }) { dropLines(line.id) }
            }
        }
    }

    /// A conversation is where a comment on lines goes: on them, as they're counted now or were then, or on the file.
    private func isOn(_ thread: ReviewThread, _ draft: PullRequestDraft.OnLines) -> Bool {
        guard thread.path == draft.path else { return false }
        if thread.isOnFile { return draft.line == nil || isBehind(draft) }
        return thread.side == draft.side && draft.line != nil && (thread.line == draft.line || thread.originalLine == draft.line)
    }

    /// An answer is on GitHub: its box goes, unless something was added to it meanwhile.
    private func wasSent(_ text: String, from reply: WrittenText?, to thread: String) {
        guard let rest = reply?.text.added(after: text) else { return }
        if rest.isEmpty {
            replies[thread] = nil
            if replyingTo == thread { replyingTo = nil }
        } else {
            reply?.text = rest
        }
    }

    private func toast(_ text: String) { pulls?.repository?.showToast(text) }

    // MARK: The conversation

    func postComment() {
        let text = comment.text.asSent
        guard !text.isEmpty, let id = details?.description.id else { return }
        send(Self.key(.comment), "post the comment", text: text) {
            try await $0.addComment(text, to: id)
        } done: { [self] event in
            comment.text = comment.text.added(after: text) ?? comment.text
            change { $0.add(event) }
            // Where it shows.
            if filter == .unresolved { filter = .all }
            endRequest += 1
            toast("Comment posted to #\(number)")
        }
    }

    /// Opens the box for an answer, with what was written in it before.
    func reply(in thread: ReviewThread) {
        if thread.isResolved { unfoldedThreads.insert(thread.id) }
        if replies[thread.id] == nil { replies[thread.id] = written("") }
        replyingTo = thread.id
        wantsFocus = .reply(thread.id)
    }

    func sendReply(in thread: ReviewThread) {
        let text = (replies[thread.id]?.text ?? "").asSent, review = details?.pendingReview?.id
        // (Not into a review that is just being submitted, or thrown away.)
        guard !text.isEmpty, !isReviewEnding else { return }
        send(Self.key(.reply(thread.id)), "post the reply", text: text) {
            try await $0.reply(text, in: thread.id, review: review)
        } done: { [self] comment in
            wasSent(text, from: replies[thread.id], to: thread.id)
            change { $0.add(comment, to: thread.id) }
            toast(comment.isPending ? "Added to your review · send it with Review" : "Replied on " + thread.place)
        }
    }

    /// Cancel: the answer goes, and can be brought back for a moment.
    func discardReply(in thread: ReviewThread) {
        let reply = replies[thread.id]
        replies[thread.id] = nil
        replyingTo = nil
        guard let reply, !reply.isBlank else { return }
        pulls?.repository?.showToast("Reply discarded") { [weak self] in
            self?.replies[thread.id] = reply
            self?.reply(in: thread)
        }
    }

    func setResolved(_ isResolved: Bool, _ thread: ReviewThread) {
        guard canSend else { return }
        change { $0.setResolved(isResolved, thread: thread.id) }
        unfoldedThreads.remove(thread.id)
        if replyingTo == thread.id { replyingTo = nil }
        toast(isResolved ? "Resolved the conversation on \(thread.name)" : "The conversation on \(thread.name) is open again")
        sendSwitches("resolve:" + thread.id, [thread.id], isResolved, what: { $1 ? "resolve the conversation" : "open the conversation again" }) { client, _, isOn in
            try await client.setResolved(isOn, thread: thread.id)
        } done: { [self] answer in
            change { $0.setResolution(answer, thread: thread.id) }
        } failed: { [self] answer, _ in
            change { $0.setResolution(answer ?? thread.resolution, thread: thread.id) }
        }
    }

    /// Quote Reply: the text goes into the box where an answer to it is written, over what's in there.
    func quote(_ comment: HostingComment, in thread: ReviewThread?) {
        let lines = comment.markdown.replacing("\r\n", with: "\n").asSent.split(separator: "\n", omittingEmptySubsequences: false)
        let quoted = lines.map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n") + "\n\n"
        if let thread {
            add(quoted, to: thread)
        } else {
            self.comment.text = Self.text(self.comment.text, with: quoted)
            wantsFocus = .comment
            endRequest += 1
        }
    }

    /// Puts a text into the box for an answer, under what's in it.
    private func add(_ text: String, to thread: ReviewThread) {
        if let there = replies[thread.id] { there.text = Self.text(there.text, with: text) } else { replies[thread.id] = written(text) }
        reply(in: thread)
    }

    private static func text(_ there: String, with more: String) -> String { there.isBlank ? more : there.asSent + "\n\n" + more }

    // MARK: Texts that are there

    func edit(_ comment: HostingComment) {
        if edits[comment.id] == nil { edits[comment.id] = written(comment.markdown.replacing("\r\n", with: "\n")) }
        wantsFocus = .edit(comment.id)
    }

    /// Esc: closes the box, unless something in it would be lost.
    func leaveEditing(_ comment: HostingComment) {
        if edits[comment.id]?.text.asSent == comment.markdown.replacing("\r\n", with: "\n").asSent { edits[comment.id] = nil }
    }

    func discardEdit(_ comment: HostingComment) {
        leaveEditing(comment)
        guard let edit = edits[comment.id] else { return }
        edits[comment.id] = nil
        pulls?.repository?.showToast("Changes discarded") { [weak self] in
            self?.edits[comment.id] = edit
            self?.wantsFocus = .edit(comment.id)
        }
    }

    func update(_ comment: HostingComment, _ place: HostingCommentPlace) {
        leaveEditing(comment)
        guard let text = edits[comment.id]?.text.asSent, !text.isEmpty || place == .description else { return }
        let what = place == .description ? "the description" : "the comment"
        send(Self.key(.edit(comment.id)), "update " + what) {
            try await $0.edit(place, comment.id, to: text)
        } done: { [self] changed in
            edits[comment.id] = nil
            change {
                $0.update(comment.id) { there in
                    there.markdown = changed.markdown
                    there.html = changed.html
                    there.edited = changed.edited
                }
            }
            toast("Updated " + what)
        }
    }

    func askToDelete(_ comment: HostingComment, _ place: HostingCommentPlace) {
        pulls?.repository?.confirmation = Confirmation(
            title: "Delete this comment?",
            message: comment.isPending ? "It’s taken out of your review." : "It’s deleted on GitHub, for everyone. This can’t be undone.",
            confirmTitle: "Delete") { [weak self] in self?.delete(comment, place) }
    }

    func delete(_ comment: HostingComment, _ place: HostingCommentPlace) {
        send("delete:" + comment.id, "delete the comment") {
            try await $0.delete(place, comment.id)
        } done: { [self] in
            edits[comment.id] = nil
            change { $0.remove(comment.id) }
            toast(comment.isPending ? "Removed the comment from your review" : "Comment deleted")
        }
    }

    func react(_ kind: HostingReaction.Kind, to comment: HostingComment) {
        guard canSend, details?.canReact == true else { return }
        let before = comment.reactions, isOn = before.first { $0.kind == kind }?.isYours != true
        var after = before
        if let at = after.firstIndex(where: { $0.kind == kind }) {
            after[at].count += isOn ? 1 : -1
            after[at].isYours = isOn
            if let you = details?.viewer { if isOn { after[at].people.append(you) } else { after[at].people.removeAll { $0.login == you.login } } }
            after.removeAll { $0.count < 1 }
        } else {
            after.append(HostingReaction(kind: kind, count: 1, isYours: true, people: [details?.viewer].compactMap(\.self)))
            after.sort { HostingReaction.Kind.allCases.firstIndex(of: $0.kind)! < HostingReaction.Kind.allCases.firstIndex(of: $1.kind)! }
        }
        let shown = after
        change { $0.update(comment.id) { $0.reactions = shown } }
        sendSwitches("react:" + comment.id, [kind.rawValue], isOn, what: { $1 ? "add the reaction" : "take the reaction back" }) { client, names, isOn in
            try await client.react(names.first.flatMap(HostingReaction.Kind.init) ?? kind, on: isOn, to: comment.id)
        } done: { [self] reactions in
            change { $0.update(comment.id) { $0.reactions = reactions } }
        } failed: { [self] reactions, _ in
            change { $0.update(comment.id) { $0.reactions = reactions ?? before } }
        }
    }

    // MARK: Lines

    /// Opens the box under a line, or at the top of a file (`line` nil). `extending` (⇧): the open one takes the lines up to
    /// this one, when they're in the same piece of the changes.
    func write(on path: String, side: ReviewThread.Side = .new, line: Int?, extending: Bool = false) {
        guard canCommentOnLines, let head = shownCommit else { return }
        if extending, let line, let at = lineDrafts.firstIndex(where: { $0.id == composing }), lineDrafts[at].path == path, lineDrafts[at].side == side,
           lineDrafts[at].commit == head, let from = lineDrafts[at].begunAt, isOnePiece(path, side, min(from, line) ... max(from, line)) {
            var changed = lineDrafts[at]
            changed.line = max(from, line)
            changed.firstLine = from == line ? nil : min(from, line)
            lineDrafts[at] = changed
            wantsFocus = .lines(changed.id)
            return
        }
        leaveLines()
        // One that was begun there goes on.
        if let there = lineDrafts.first(where: { $0.path == path && $0.side == side && $0.line == line && !isBehind($0) }) {
            composing = there.id
        } else {
            composing = begin(PullRequestDraft.OnLines(path: path, side: side, line: line, begunAt: line, commit: head), text: "")
        }
        wantsFocus = composing.map(Box.lines)
        if files.first(where: { $0.path == path }).map(isFolded) == true { folds[path] = false }
        // At the top of the file, which may be out of sight.
        if line == nil { fileRequest = FileRequest(path: path) }
    }

    /// GitHub takes a range only from one piece of the changes.
    private func isOnePiece(_ path: String, _ side: ReviewThread.Side, _ lines: ClosedRange<Int>) -> Bool {
        changes?.files.first { $0.path == path }?.takes(lines, side) ?? false
    }

    private func begin(_ new: PullRequestDraft.OnLines, text: String) -> UUID {
        lineTexts[new.id] = written(text)
        lineDrafts.append(new)
        return new.id
    }

    private func dropLines(_ id: UUID) {
        if composing == id { composing = nil }
        lineDrafts.removeAll { $0.id == id }
        lineTexts[id] = nil
    }

    /// Esc, or another line: what was written stays as a draft under its line.
    func leaveLines() {
        composing = nil
        for line in lineDrafts where lineTexts[line.id]?.isBlank != false { dropLines(line.id) }
    }

    func resume(_ id: UUID) {
        leaveLines()
        composing = id
        wantsFocus = .lines(id)
    }

    func discardLines(_ id: UUID) {
        guard let line = lineDrafts.first(where: { $0.id == id }), let text = lineTexts[id]?.text else { return }
        dropLines(id)
        guard !text.isBlank else { return }
        pulls?.repository?.showToast("Draft discarded") { [weak self] in
            guard let self else { return }
            resume(begin(line, text: text))
        }
    }

    /// Sends a comment on lines: right away, or with the review it begins or belongs to.
    func post(_ id: UUID, inReview: Bool) {
        guard let draft = lineDrafts.first(where: { $0.id == id }), let text = lineTexts[id]?.text.asSent, !text.isBlank, !isReviewEnding,
              let pull = details?.description.id else { return }
        let review = details?.pendingReview?.id
        send(Self.key(.lines(id)), "post the comment", text: text, rereads: false) { [self] client -> ReviewThread? in
            // In a review GitHub counts lines in the last commit. One that isn't here yet comes in first: its changes say where the
            // lines are now, and whether they're still the same.
            if review != nil, draft.line != nil {
                let now: (base: String, head: String)
                do { now = try await client.pullRequestCommits(of: source.fullName, number: number) }
                catch let problem as HostingProblem { throw ReviewCheckFailure(problem: problem) }
                if now.head != details?.pull.headCommit {
                    change {
                        $0.baseCommit = now.base
                        $0.pull.headCommit = now.head
                    }
                }
            }
            if loadingChanges != nil { await changesTask?.value }
            let written = lineDrafts.first { $0.id == id } ?? draft, head = details?.pull.headCommit ?? draft.commit
            let isOnFile = written.line == nil || (written.commit != head && (inReview || review != nil))
            let thread = NewReviewThread(path: written.path, line: isOnFile ? nil : written.line, firstLine: isOnFile ? nil : written.firstLine, side: written.side, text: text)
            if let review { return try await client.addThread(thread, to: review) }
            try await client.beginThread(thread, on: pull, commit: isOnFile ? head : written.commit, isPending: inReview)
            return nil
        } done: { [self] begun in
            if let begun {
                change { $0.add(begun) }
                refresh()
            } else {
                // GitHub doesn't say what it made of it: the box stays until the page has it.
                await reread()
            }
            let written = lineDrafts.first { $0.id == id } ?? draft, isBehind = written.line != nil && written.commit != details?.pull.headCommit
            dropLines(id)
            toast(!inReview && review == nil ? "Commented on " + written.place : isBehind ? "Added to your review, on the file: its lines changed since"
                : "Added to your review · send it with Review")
        }
    }

    // MARK: The review

    var reviewDecision: ReviewDecision { pull?.isYours == true ? .comment : decision }

    /// GitHub wants words with everything but an approval, or comments on lines.
    var canSubmitReview: Bool { canEndReview && (reviewDecision == .approve || !reviewWords.isBlank || !pendingComments.isEmpty) }

    /// The review can be sent, or thrown away: all that's in it goes the same way, so all of it has to be here to be seen. And
    /// what's on its way into it or out of it comes first: a comment that was just taken out would go out with it all the same.
    var canEndReview: Bool {
        canSend && details?.isReviewComplete == true && !isReviewEnding
            && !sending.contains { key in ["delete:", "lines:", "reply:", "edit:"].contains { key.hasPrefix($0) } }
    }

    /// The review is on its way, or being thrown away: until that's done nothing goes into it or out of it.
    var isReviewEnding: Bool { isSending(.review) || sending.contains("discard") }

    /// Its box opens with the words GitHub keeps with a review that was begun, when there are none here. Once: when you take them
    /// out they don't come back.
    func bringReviewWords() {
        guard let begun = details?.pendingReview, !begun.text.isBlank, hasWordsOf != begun.id else { return }
        hasWordsOf = begun.id
        if reviewWords.isBlank { reviewWords.text = begun.text }
    }

    func submitReview() {
        guard canSubmitReview, let details, let displayed = details.reviewSnapshot else { return }
        let decision = reviewDecision, text = reviewWords.text.asSent, count = pendingComments.count
        let author = details.pull.author.displayName
        let wasAsked = pull?.waitsOnYou == true
        send(Self.key(.review), "submit the review", text: text.isEmpty ? nil : text) {
            try await $0.submitReview(displayed, decision, text: text)
        } done: { [self] event in
            reviewWords.text = ""
            self.decision = .comment
            isReviewing = false
            change {
                $0.submitted(event, decision)
                // (GitHub takes a request to a team back once one of them has reviewed.)
                if wasAsked { $0.pull.asksTeam = false }
            }
            if filter == .unresolved { filter = .all }
            side = .conversation
            endRequest += 1
            let said = switch decision {
            case .approve: "Approved #\(number) · \(author) gets a notification"
            case .requestChanges: "Requested changes on #\(number)"
            case .comment: "Review sent to #\(number)" + (count == 0 ? "" : " with " + Formatters.count(count, "comment", "comments"))
            }
            toast(said)
        }
    }

    /// Takes a comment out of the review. It can be brought back for a moment, as a draft where it was.
    func takeOut(_ comment: HostingComment, of thread: ReviewThread) {
        guard !isReviewEnding else { return }
        send("delete:" + comment.id, "remove the comment from your review") {
            try await $0.delete(.thread, comment.id)
        } done: { [self] in
            change { $0.remove(comment.id) }
            pulls?.repository?.showToast("Removed the comment from your review") { [weak self] in
                guard let self, let head = details?.pull.headCommit else { return }
                if thread.isPending, thread.comments.first?.id == comment.id {
                    let line = thread.isOnFile ? nil : thread.line
                    _ = begin(.init(path: thread.path, side: thread.side, line: line, firstLine: thread.firstLine, begunAt: line, commit: head), text: comment.markdown)
                } else {
                    add(comment.markdown, to: thread)
                }
            }
        }
    }

    func askToDiscardReview() {
        guard canEndReview, let displayed = details?.reviewSnapshot, details?.pendingReview != nil else { return }
        let count = pendingComments.count
        pulls?.repository?.confirmation = Confirmation(
            title: "Discard your review of #\(number)?",
            message: count == 0 ? "Nobody else has seen it yet." : (count == 1 ? "Its comment hasn’t" : "Its \(count) comments haven’t") + " been sent, and can’t be brought back.",
            confirmTitle: "Discard Review") { [weak self] in
                guard let self, canEndReview, details?.reviewSnapshot == displayed else { return }
                // Its box is empty at once: what's written there from now on is for the next one.
                let words = reviewWords.text, kind = decision
                reviewWords.text = ""
                decision = .comment
                send("discard", "discard the review") {
                    try await $0.discardReview(displayed)
                } done: { [self] in
                    change {
                        $0.pendingReview = nil
                        for thread in $0.threads { for comment in thread.comments where comment.isPending { $0.remove(comment.id) } }
                    }
                    toast("Review discarded")
                } failed: { [self] _ in
                    if reviewWords.isBlank { (reviewWords.text, decision) = (words, kind) }
                }
            }
        isReviewing = false
    }

    // MARK: Files

    /// Marks files as viewed, or not. Viewed ones fold, and after the one you were reading the next one you haven't viewed
    /// comes up.
    func setViewed(_ isViewed: Bool, _ paths: [String]) {
        guard canMarkViewed, canSend, let id = details?.description.id else { return }
        let changed = paths.filter { path in files.first { $0.path == path }?.isViewed != isViewed }
        guard !changed.isEmpty else { return }
        let at = side == .changes ? files.firstIndex { $0.path == currentFile } : nil
        // One above what you're reading stays as open as it is, or everything under it would move.
        for (index, file) in files.enumerated() where changed.contains(file.path) { folds[file.path] = at.map { index < $0 } == true ? isFolded(file) : nil }
        change { $0.setViewed(isViewed, Set(changed)) }
        if isViewed, let at, changed.contains(files[at].path), let next = (files[(at + 1)...] + files[..<at]).first(where: { !$0.isViewed }) {
            show(file: next.path)
        }
        sendSwitches("viewed", changed, isViewed, together: true, what: { "mark the \($0.count == 1 ? "file" : "files") as \($1 ? "" : "not ")viewed" }) { client, paths, isViewed in
            try await client.setViewed(isViewed, paths, in: id)
        } taken: { answer in
            (answer.done, answer.problem)
        } failed: { [self] _, there in
            change { for isViewed in [true, false] { $0.setViewed(isViewed, Set(there.filter { $0.value == isViewed }.keys)) } }
        }
    }

    // MARK: Reviewers, checks, drafts

    /// Looks up who can be asked: everyone the repository lets in, or the ones whose name or login has `text` in it.
    func findPeople(matching text: String = "") {
        guard let pulls, let repository = details?.repository, canSend else { return }
        peopleTask?.cancel()
        peopleTask = Task { [weak self, login, source] in
            if !text.isEmpty { try? await Task.sleep(for: .seconds(0.3)) }
            guard !Task.isCancelled, let found = try? await pulls.ask(about: source, as: login, { try await $0.reviewers(in: repository, matching: text) }), !Task.isCancelled else { return }
            guard let self else { return }
            // What a name found joins what's known.
            let known = people ?? []
            people = known + found.filter { person in !known.contains { $0.login == person.login } }
        }
    }

    func askForReview(_ person: HostingPerson, again: Bool = false) {
        guard let details, canSend, !sending.contains("ask:" + person.login) else { return }
        let isDraft = details.pull.isDraft, before = details
        change { $0.asked(person) }
        send("ask:" + person.login, "ask for the review") { [number] in
            try await $0.askForReview([person.login], number: number, in: before.repository)
        } done: { [self] in
            toast(isDraft ? "\(person.displayName) hears about #\(number) once it’s ready for review" : "Asked \(person.displayName) to review #\(number)" + (again ? " again" : ""))
        } failed: { [self] _ in
            change { $0.putBack(person, from: before) }
        }
    }

    func takeBackRequest(to person: HostingPerson) {
        guard let before = details, canSend, !sending.contains("ask:" + person.login) else { return }
        change { $0.tookBackRequest(to: person) }
        send("ask:" + person.login, "take back the request") { [number] in
            try await $0.takeBackRequest(to: person.login, number: number, in: before.repository)
        } done: { [self] in
            toast("Took back the request to \(person.displayName)")
        } failed: { [self] _ in
            change { $0.putBack(person, from: before) }
        }
    }

    /// The runs of GitHub Actions with jobs that failed, once all of their jobs are done: GitHub doesn't run any again before.
    /// (Another service runs its checks again on its own page.)
    var failedRuns: [Int] {
        guard isOpen, details?.access == .write else { return [] }
        func runs(_ outcomes: HostingCheck.Outcome...) -> Set<Int> { Set((checks ?? []).filter { outcomes.contains($0.outcome) }.compactMap(\.run)) }
        return runs(.failed).subtracting(runs(.running, .waiting)).sorted()
    }

    func rerunFailedChecks() {
        let runs = failedRuns
        guard !runs.isEmpty, let repository = details?.repository else { return }
        let again = (checks ?? []).filter { $0.outcome == .failed && $0.run.map(runs.contains) == true }
        send("rerun", again.count == 1 ? "run the check again" : "run the checks again", rereads: false) {
            for run in runs { try await $0.rerunFailedJobs(run: run, in: repository) }
        } done: { [self] in
            change { details in
                guard let checks = details.checks else { return }
                details.checks = checks.map { check in
                    guard again.contains(where: { $0.id == check.id }) else { return check }
                    var check = check
                    (check.outcome, check.note, check.started, check.finished) = (.waiting, nil, nil, nil)
                    return check
                }
                if let checks = details.checks { details.pull.checks = ChecksSummary(checks) }
            }
            toast("Re-running " + Formatters.count(again.count, "failed check", "failed checks") + " on GitHub Actions")
            // It takes GitHub a moment to start them.
            pulls?.remoteChanged(pushed: true)
        }
    }

    func markReady() {
        guard let details, details.pull.isDraft else { return }
        let id = details.description.id, asks = details.pull.reviewers.contains { $0.verdict == .requested } || details.pull.asksTeam
        send("ready", "mark it as ready for review") {
            try await $0.markReady(id)
        } done: { [self] in
            change { $0.pull.isDraft = false }
            toast("#\(number) is ready for review" + (asks ? " · reviewers get a notification" : ""))
        }
    }
}

extension ReviewThread {
    /// "CalendarService.swift".
    var name: String { (path as NSString).lastPathComponent }

    /// "CalendarService.swift, lines 27–31".
    var place: String { Self.place(name, isOnFile ? nil : line ?? originalLine, line == nil ? originalFirstLine : firstLine) }

    static func place(_ name: String, _ line: Int?, _ firstLine: Int?) -> String {
        guard let line else { return name }
        return name + (firstLine.map { $0 < line ? ", lines \($0)–\(line)" : ", line \(line)" } ?? ", line \(line)")
    }
}

extension PullRequestDraft.OnLines {
    var place: String { ReviewThread.place((path as NSString).lastPathComponent, line, firstLine) }
}
