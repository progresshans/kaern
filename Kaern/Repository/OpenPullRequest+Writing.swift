import AppKit
import KaernKit

/// What you write on an open pull request. Every text is a draft until it's sent, which only you do; once it is, it shows at
/// once, and the page is read again.
extension OpenPullRequest {
    typealias Box = PullRequestDraftSession.Box

    /// Where a comment on lines that isn't sent goes in the changes: its box, or one row that leads back to it.
    struct LinePlace: Equatable, Identifiable {
        var id: UUID
        var side: ReviewThread.Side
        /// `nil`: at the top of its file, because it's about the file, or because its lines are an earlier commit's.
        var line: Int?
        var firstLine: Int?
        var isOpen: Bool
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
        // Reading a saved draft must not schedule a write of an old copy.
        drafts.removeEmptyLines()
        updateLinePlaces()
    }

    /// The commit the changes that show go to. (Those of a newer one may still be on their way.)
    private var shownCommit: String? { commit == nil ? changes?.head ?? details?.pull.headCommit : details?.pull.headCommit }

    /// It's about lines of earlier changes that changed since, or aren't in the changes anymore. (The others go along with new
    /// ones.) GitHub takes a comment on those as a single one only, on their commit: in a review it goes on the file.
    func isBehind(_ draft: PullRequestDraft.OnLines) -> Bool {
        guard draft.line != nil else { return false }
        if draft.commit != shownCommit { return true }
        // The changes may begin somewhere else: the base branch has some of their commits by now, or it's another one.
        guard commit == nil, let base = draft.base, let now = changes?.base else { return false }
        return base != now
    }

    /// Where the changes to the last commit begin, once they're the ones that show.
    var changesBase: String? { commit == nil && loadingChanges == nil && changes?.head == details?.pull.headCommit ? changes?.base : nil }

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
    var canSend: Bool { !isClosed && login != nil && details != nil && draftNote == nil }
    /// (A locked conversation is for the people who can write to the repository.)
    var canComment: Bool { details.map { !$0.isLocked || $0.access == .write } ?? false }
    /// Comments on lines are about all of the changes, not one commit's.
    var canCommentOnLines: Bool { canComment && commit == nil }
    /// Someone else's open one is there to be reviewed. A review you began stays until it's sent or thrown away, on your own and on
    /// one that was merged meanwhile, too: GitHub takes those, and what you write on lines goes into it until then.
    var canReview: Bool { details != nil && (isReviewing || hasBegunReview || (isOpen && pull?.isYours == false)) }
    /// GitHub has a review of yours that wasn't sent, or words for one are here.
    var hasBegunReview: Bool { details?.pendingReview != nil || !pendingComments.isEmpty || !reviewWords.isBlank }
    var canAskForReviews: Bool { isOpen && details.map { $0.access >= .triage } ?? false }

    func toast(_ text: String) { if !isClosed { pulls?.repository?.showToast(text) } }

    // MARK: The conversation

    func postComment() {
        let text = comment.text.asSent
        guard !text.isEmpty, let id = details?.description.id else { return }
        send(.text(.comment), "post the comment") {
            try await $0.addComment(text, to: id)
        } done: { [self] event in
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
        if replies[thread.id] == nil { drafts.replies[thread.id] = drafts.written("") }
        replyingTo = thread.id
        wantsFocus = .reply(thread.id)
    }

    func sendReply(in thread: ReviewThread) {
        let text = (replies[thread.id]?.text ?? "").asSent, review = details?.pendingReview?.id
        // (Not into a review that is just being submitted, or thrown away.)
        guard !text.isEmpty, !isReviewEnding else { return }
        send(.text(.reply(thread.id)), "post the reply") {
            try await $0.reply(text, in: thread.id, review: review)
        } done: { [self] comment in
            change { $0.add(comment, to: thread.id) }
            toast(comment.isPending ? "Added to your review · send it with Review" : "Replied on " + thread.place)
        }
    }

    /// Cancel: the answer goes, and can be brought back for a moment.
    func discardReply(in thread: ReviewThread) {
        let reply = replies[thread.id]
        drafts.replies[thread.id] = nil
        replyingTo = nil
        guard let reply, !reply.isBlank else { return }
        pulls?.repository?.showToast("Reply discarded") { [weak self] in
            // (Under one that was begun there meanwhile.)
            self?.add(reply.text, to: thread)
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
            self.comment.append(quoted)
            wantsFocus = .comment
            endRequest += 1
        }
    }

    /// Puts a text into the box for an answer, under what's in it.
    func add(_ text: String, to thread: ReviewThread) {
        if let there = replies[thread.id] { there.append(text) } else { drafts.replies[thread.id] = drafts.written(text) }
        reply(in: thread)
    }

    // MARK: Texts that are there

    func edit(_ comment: HostingComment) {
        if edits[comment.id] == nil { drafts.edits[comment.id] = drafts.written(comment.markdown.replacing("\r\n", with: "\n")) }
        wantsFocus = .edit(comment.id)
    }

    /// Esc: closes the box, unless something in it would be lost.
    func leaveEditing(_ comment: HostingComment) {
        if edits[comment.id]?.text.asSent == comment.markdown.replacing("\r\n", with: "\n").asSent { drafts.edits[comment.id] = nil }
    }

    func discardEdit(_ comment: HostingComment) {
        leaveEditing(comment)
        guard let edit = edits[comment.id] else { return }
        drafts.edits[comment.id] = nil
        pulls?.repository?.showToast("Changes discarded") { [weak self] in
            guard let self else { return }
            leaveEditing(comment)
            // Under others that were begun there meanwhile. (Set, so it isn't taken for what may be on its way to GitHub.)
            if let there = edits[comment.id] { there.text = there.text.asSent + "\n\n" + edit.text } else { drafts.edits[comment.id] = edit }
            wantsFocus = .edit(comment.id)
        }
    }

    func update(_ comment: HostingComment, _ place: HostingCommentPlace) {
        leaveEditing(comment)
        guard let text = edits[comment.id]?.text.asSent, !text.isEmpty || place == .description else { return }
        let what = place == .description ? "the description" : "the comment"
        send(.text(.edit(comment.id)), "update " + what) {
            try await $0.edit(place, comment.id, to: text)
        } done: { [self] changed in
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
        send(.delete(comment.id), "delete the comment") {
            try await $0.delete(place, comment.id)
        } done: { [self] in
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
           !isBehind(lineDrafts[at]), let from = lineDrafts[at].begunAt, isOnePiece(path, side, min(from, line) ... max(from, line)) {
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
            composing = drafts.begin(PullRequestDraft.OnLines(path: path, side: side, line: line, begunAt: line, commit: head, base: changes?.base), text: "")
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

    /// Esc, or another line: what was written stays as a draft under its line.
    func leaveLines() {
        composing = nil
        drafts.removeEmptyLines()
    }

    func resume(_ id: UUID) {
        leaveLines()
        composing = id
        wantsFocus = .lines(id)
    }

    func discardLines(_ id: UUID) {
        guard let line = lineDrafts.first(where: { $0.id == id }), let text = lineTexts[id]?.text else { return }
        drafts.dropLines(id)
        guard !text.isBlank else { return }
        pulls?.repository?.showToast("Draft discarded") { [weak self] in
            guard let self else { return }
            resume(bringBack(line, text: text))
        }
    }

    /// Undo: a comment on lines is a draft again. There may be other changes since, and then it goes along with its lines, as the
    /// drafts that stayed did.
    @discardableResult
    func bringBack(_ line: PullRequestDraft.OnLines, text: String) -> UUID {
        let id = drafts.begin(line, text: text)
        if isBehind(line) { loadChanges(again: true) }
        return id
    }

    /// Sends a comment on lines: right away, or with the review it begins or belongs to.
    func post(_ id: UUID, inReview: Bool) {
        guard let draft = lineDrafts.first(where: { $0.id == id }), let text = lineTexts[id]?.text.asSent, !text.isBlank, !isReviewEnding,
              let pull = details?.description.id else { return }
        let review = details?.pendingReview?.id
        send(.text(.lines(id)), "post the comment", rereads: false) { [self] client -> (thread: ReviewThread?, isOnFile: Bool) in
            // In a review GitHub counts lines in the last commit, and the old side's always where the branch leaves its base now. What
            // isn't here yet comes in first: its changes say where the lines are now, and whether they're still the same.
            if draft.line != nil, review != nil || draft.side == .old {
                let now: (base: String, head: String)
                do { now = try await client.pullRequestCommits(of: source.fullName, number: number) }
                catch let problem as HostingProblem { throw ReviewCheckFailure(problem: problem) }
                if now.head != details?.pull.headCommit || now.base != details?.baseCommit {
                    change {
                        $0.baseCommit = now.base
                        $0.pull.headCommit = now.head
                    }
                }
            }
            if loadingChanges != nil { await changesTask?.value }
            let written = lineDrafts.first { $0.id == id } ?? draft, head = details?.pull.headCommit ?? draft.commit
            var isOnFile = written.line == nil || (written.commit != head && (inReview || review != nil))
            if !isOnFile { isOnFile = await !isStillCounted(written) }
            let thread = NewReviewThread(path: written.path, line: isOnFile ? nil : written.line, firstLine: isOnFile ? nil : written.firstLine, side: written.side, text: text)
            if let review { return try await (client.addThread(thread, to: review), isOnFile) }
            try await client.beginThread(thread, on: pull, commit: isOnFile ? head : written.commit, isPending: inReview)
            return (nil, isOnFile)
        } done: { [self] sent in
            if let begun = sent.thread {
                change { $0.add(begun) }
                refresh()
            } else {
                // GitHub doesn't say what it made of it: the box stays until the page has it.
                await reread()
            }
            let written = lineDrafts.first { $0.id == id } ?? draft, lostLines = sent.isOnFile && draft.line != nil
            toast(!inReview && review == nil ? (lostLines ? "Commented on the file: the lines changed since" : "Commented on " + written.place)
                : lostLines ? "Added to your review, on the file: its lines changed since" : "Added to your review · send it with Review")
        }
    }

    /// GitHub's changes to a comment's commit begin where they did when it was written, so its lines are the ones it's about. (When
    /// the base couldn't be fetched that isn't known. The new side's lines are counted in the commit, so those are right anyway.)
    private func isStillCounted(_ draft: PullRequestDraft.OnLines) async -> Bool {
        guard let base = draft.base, let tip = details?.baseCommit, let git = pulls?.git else { return true }
        guard let now = try? await beginning(of: draft.commit, from: tip, in: git) else { return draft.side == .new }
        return now == base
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
