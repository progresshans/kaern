#if DEBUG
import AppKit
import KaernKit

/// Debug commands for pull requests (the sidebar's section and the list), and what `dump` says about them. GitHub is
/// the stand-in a check runs (`-KaernGitHubAPI`, `checks/github.py`).
extension DebugDriver {
    static let pullRequestCommands: Set<String> = ["pulls"]

    /// pulls list | leave | filter all|mine|review | closed on|off | query [text] | oldest on|off | more | refresh |
    /// open <n> | choose <owner/name> | signIn | token <text> (typed into the sign-in sheet, then Return) | signOut <login> |
    /// browser [again|cancel] | callback <address> |
    /// front (Kaern comes to the front) | online on|off | card <n>|toolbar|off (what shows about one under the pointer on its label,
    /// or from the toolbar) | checkout on|off (its popover) | checkOut <name> [stash] | mergeBase (asks) | graph (Show in Graph)
    ///
    /// On the page of the one that's open: side conversation|changes | show all|unresolved|mine | new (the pill) | file <path> |
    /// step <n> (‹ › in the bar) | arrow <n> (in the list) | commit <id>|all | thread <id> (its place in the changes) |
    /// unfold <thread> | fold <path> | outdated <path> | files <text> (the filter) | hideViewed on|off | reload | link <address>
    ///
    /// Writing on it ("\n" in a text is a new line): type <text> (into the box with the keyboard) | mark <text> (as an input method
    /// does before a word is finished) | comment <text> | post | reply <thread> | answer <thread> <text> | sendReply <thread> |
    /// cancelReply <thread> | resolve <thread> on|off | react <comment> <kind> | quote <comment> | edit <comment> | edited <comment> <text> |
    /// update <comment> | cancelEdit <comment> | delete <comment> (asks) | write <old|new> <line, 0: the file> <path> | extend <old|new> <line> <path> |
    /// written <text> | leaveLines | resume | discardLines | send single|review | review on|off | decide <kind> | summary <text> | submit |
    /// takeOut <comment> | discardReview (asks) | viewed <path> | viewedFolder <path> | asking on|off | ask <login> | unask <login> | rerun | ready |
    /// bringBack (Undo in the toast) | plus <old|new> <line> <path> (its "+" shows as under the pointer: test windows get no hover)
    func pullRequests(_ args: [String]) {
        guard let window, let tab = window.activeTab else { return }
        let repository = app.repository(for: tab.path)
        let pulls = repository.pullRequests
        let rest = args.dropFirst().joined(separator: " ")
        switch args.first {
        case "list": pulls.showList()
        case "leave": repository.screen = nil
        case "filter": pulls.filter = PullRequestsModel.Filter(rawValue: rest) ?? .all
        case "closed": pulls.showsClosed = rest != "off"
        case "query": pulls.query = rest
        case "oldest": pulls.oldestFirst = rest != "off"
        case "more": pulls.readMore()
        case "refresh": pulls.refresh()
        case "open": if let number = Int(rest) { pulls.open(number) }
        // choose <owner/name> | choose <server/owner/name>
        case "choose": pulls.sources.first { $0.fullName == rest || "\($0.host)/\($0.fullName)" == rest }.map(pulls.choose)
        case "signIn": pulls.isSigningIn = rest != "off"
        case "token": typeToken(rest)
        case "signOut": HostingAccount.all.filter { $0.login == rest }.forEach { $0.remove() }
        // Signing in in the browser: browser | browser again | browser cancel | callback <address> (what GitHub sent back)
        case "browser":
            switch rest {
            case "again": BrowserSignIn.shared.openAgain()
            case "cancel": BrowserSignIn.shared.cancel()
            default: BrowserSignIn.shared.start()
            }
        case "callback": URL(string: rest).map(BrowserSignIn.shared.receive)
        case "front": pulls.appBecameActive()
        case "side", "show", "new", "file", "step", "arrow", "commit", "thread", "unfold", "fold", "outdated", "files", "hideViewed", "reload", "link":
            if let page = pulls.shownPage { onPage(page, args.first ?? "", rest) }
        case "online": AutoFetcher.shared.debugSetOnline(rest != "off")
        // card <n>: the card a label shows under the pointer | card toolbar: the popover of the toolbar's | card off
        case "card": DebugPullRequestCard.shared.number = rest == "toolbar" ? 0 : Int(rest)
        default: if let page = pulls.shownPage { write(on: page, args.first ?? "", args.dropFirst().first ?? "", rest) }
        }
    }

    /// A comment of the page, where it is, and its conversation.
    private func find(_ id: String, on page: OpenPullRequest) -> (comment: HostingComment, place: HostingCommentPlace, thread: ReviewThread?)? {
        guard let details = page.details, let comment = details.comments.first(where: { $0.id == id }) else { return nil }
        let thread = details.threads.first { $0.comments.contains { $0.id == id } }
        let isReview = details.timeline.contains { if case .review(let words, _) = $0.kind { words.id == id } else { false } }
        return (comment, thread != nil ? .thread : id == details.description.id ? .description : isReview ? .review : .conversation, thread)
    }

    /// ⋯ on a comment.
    func commentMenu(_ id: String) -> NSMenu? {
        guard let window, let tab = window.activeTab, let page = app.repository(for: tab.path).pullRequests.shownPage, let found = find(id, on: page) else { return nil }
        return ContextMenus.commentMenu(found.comment, found.place, found.thread, page)
    }

    /// `first`: the first word after the command; `rest`: all of them.
    private func write(on page: OpenPullRequest, _ command: String, _ first: String, _ rest: String) {
        let details = page.details, repository = page.pulls?.repository
        let text = rest.replacing("\\n", with: "\n"), more = String(text.dropFirst(first.count).drop { $0 == " " })
        let thread = details?.threads.first { $0.id == first }
        let found = find(first, on: page)
        let comment = found?.comment, place = found?.place ?? .conversation, around = found?.thread
        let box = controller?.window?.firstResponder as? MarkdownTextView
        switch command {
        case "type": box?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        case "undoTyping": box?.undoManager?.undo()
        case "redoTyping": box?.undoManager?.redo()
        case "mark": box?.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        case "comment": page.comment.text = text
        case "focusComment": page.wantsFocus = .comment
        case "end":
            page.endRequest += 1
        case "post": page.postComment()
        case "reply": thread.map(page.reply(in:))
        case "answer": page.replies[first]?.text = more
        case "sendReply": thread.map(page.sendReply(in:))
        case "cancelReply": thread.map(page.discardReply(in:))
        case "resolve": if let thread { page.setResolved(more != "off", thread) }
        case "react": if let comment, let kind = HostingReaction.Kind(rawValue: more) { page.react(kind, to: comment) }
        case "quote": if let comment { page.quote(comment, in: around) }
        case "edit": comment.map(page.edit)
        case "edited": page.edits[first]?.text = more
        case "update": if let comment { page.update(comment, place) }
        case "cancelEdit": comment.map(page.discardEdit)
        case "delete": if let comment { page.askToDelete(comment, place) }
        case "write", "extend":
            let parts = more.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let line = Int(parts[0]) else { return }
            page.write(on: parts[1], side: first == "old" ? .old : .new, line: line == 0 ? nil : line, extending: command == "extend")
        case "written": if let id = page.composing { page.lineTexts[id]?.text = text }
        case "leaveLines": page.leaveLines()
        case "resume": page.lineDrafts.first.map { page.resume($0.id) }
        case "discardLines": (page.composing ?? page.lineDrafts.first?.id).map(page.discardLines)
        case "send": if let id = page.composing { page.post(id, inReview: rest == "review") }
        case "review": page.isReviewing = rest != "off"
        case "decide": page.decision = rest == "approve" ? .approve : rest == "changes" ? .requestChanges : .comment
        case "summary": page.reviewWords.text = text
        case "submit": page.submitReview()
        case "takeOut": if let comment, let around { page.takeOut(comment, of: around) }
        case "discardReview": page.askToDiscardReview()
        case "viewed": if let file = page.files.first(where: { $0.path == rest }) { page.setViewed(!file.isViewed, [rest]) }
        case "viewedFolder":
            let files = page.files.filter { $0.folder == rest }
            page.setViewed(!files.allSatisfy(\.isViewed), files.map(\.path))
        case "asking": page.isAsking = rest != "off"
        case "ask":
            let known = page.details?.pull.reviewers.first { $0.person.login == rest }
            if let person = known?.person ?? page.details?.suggestions.first(where: { $0.person.login == rest })?.person ?? page.people?.first(where: { $0.login == rest }) {
                page.askForReview(person, again: known != nil)
            }
        case "unask": details?.pull.reviewers.first { $0.person.login == rest }.map { page.takeBackRequest(to: $0.person) }
        case "rerun": page.rerunFailedChecks()
        case "ready": page.markReady()
        case "plus": page.debugPlus = rest
        case "checkout": page.isCheckingOut = rest != "off"
        case "checkOut":
            if let pull = page.pull, let remote = page.pulls?.remote?.address {
                repository?.checkOut(pull, as: first, existing: page.localBranch == first, stashing: more == "stash", remote: remote)
            }
        case "mergeBase": page.askToMergeBase()
        case "graph": if let pull = page.pull { repository?.showInGraph(pull, mergeCommit: page.details?.mergeCommit) }
        case "bringBack":
            repository?.toast?.bringBack?()
            repository?.toast = nil
        default: break
        }
    }

    private func writingDump(_ page: OpenPullRequest) -> [String: Any] {
        func line(_ written: PullRequestDraft.OnLines) -> String {
            "\(written.id == page.composing ? "open" : "draft") \(written.side.rawValue)\(written.firstLine.map { "\($0)-" } ?? "")\(written.line ?? 0)\(page.isBehind(written) ? " of \(written.countedIn.prefix(7))" : "") \(written.path): \(page.lineTexts[written.id]?.text ?? "")"
        }
        let box = controller?.window?.firstResponder as? MarkdownTextView
        let comments: [String] = (page.details?.comments ?? []).map { comment in
            let reactions = comment.reactions.map { "\($0.kind.rawValue)\($0.count)\($0.isYours ? "*" : "")" }.joined(separator: ",")
            let marks = (comment.isPending ? " pending" : "") + (comment.edited != nil ? " edited" : "") + (reactions.isEmpty ? "" : " [\(reactions)]")
            return "\(comment.id) \(comment.author.login)\(marks): \(comment.markdown.prefix(80))"
        }
        return [
            "comment": page.comment.text, "replies": page.replies.mapValues(\.text), "edits": page.edits.mapValues(\.text), "lines": page.lineDrafts.map(line),
            "review": page.reviewWords.text, "decision": page.decision.rawValue, "replying": page.replyingTo ?? "", "composing": page.composing != nil, "sending": page.sending.sorted(),
            "note": page.draftNote ?? "", "pending": page.pendingComments.map { "\($0.thread.id) \($0.comment.markdown.prefix(60))" }, "hasReview": page.details?.pendingReview != nil,
            "reviewing": page.isReviewing, "asking": page.isAsking, "canReview": page.canReview, "canAsk": page.canAskForReviews, "canSubmit": page.canSubmitReview,
            "people": page.people?.map(\.login) ?? [], "comments": comments, "threads": (page.details?.threads ?? []).map { "\($0.id) \($0.path) \($0.side.rawValue)\($0.firstLine.map { "\($0)-" } ?? "")\($0.line ?? 0) \($0.isResolved ? "resolved" : "open")\($0.isPending ? " pending" : "") \($0.comments.count)" },
            "failedRuns": page.failedRuns, "typing": box?.string ?? NSNull(), "marking": box?.hasMarkedText() ?? false, "reviewers": (page.pull?.reviewers ?? []).map { "\($0.person.login) \($0.verdict.rawValue)" },
            "canMark": page.canMarkViewed, "boxes": boxTexts,
        ]
    }

    /// What's in the boxes for Markdown, in every window and tab.
    private var boxTexts: [String] {
        func inside(_ view: NSView) -> [String] { ((view as? MarkdownTextView).map { [$0.string] } ?? []) + view.subviews.flatMap(inside) }
        return NSApp.windows.compactMap(\.contentView).flatMap(inside)
    }

    /// The number of the pull request whose page is open.
    var openPullRequest: Int? { window?.activeTab.flatMap { app.repository(for: $0.path).pullRequests.shownPage?.number } }

    private func onPage(_ page: OpenPullRequest, _ command: String, _ rest: String) {
        switch command {
        case "side": page.side = OpenPullRequest.Side(rawValue: rest) ?? .conversation
        case "show": page.filter = OpenPullRequest.Filter(rawValue: rest) ?? .all
        case "new":
            page.hasSeenNew = true
            page.newRequest += 1
        case "file": page.show(file: rest)
        case "step": page.stepFile(Int(rest) ?? 1)
        case "arrow": _ = page.step(Int(rest) ?? 1)
        case "commit": page.show(commit: rest == "all" ? nil : page.details?.commits.first { $0.id.hasPrefix(rest) }?.id)
        case "thread": page.details?.threads.first { $0.id == rest }.map(page.show(thread:))
        case "unfold": page.unfoldedThreads.insert(rest)
        case "fold": page.files.first { $0.path == rest }.map(page.toggleFold)
        case "outdated": page.filesWithOutdated.insert(rest)
        case "files": page.fileQuery = rest
        case "hideViewed": page.hidesViewed = rest != "off"
        case "reload": page.refresh()
        case "link": URL(string: rest).map(page.openLink)
        default: break
        }
    }

    private func pageDump(_ page: OpenPullRequest) -> [String: Any] {
        func line(_ entry: OpenPullRequest.Entry) -> String {
            switch entry.content {
            case .checks(let checks, _): return "checks " + ChecksLine(checks).text
            case .item(let item, let threads, let hasWords):
                let kind = "\(item.event.kind)".prefix { $0 != "(" }
                let more = threads.isEmpty ? "" : " [" + threads.map { "\($0.id) \($0.comments.count)" }.joined(separator: ", ") + "]"
                switch item.event.kind {
                case .comment(let comment): return "comment \(item.event.actor.login): \(comment.markdown.prefix(60))"
                case .review(let words, let verdict): return "review \(item.event.actor.login) \(verdict.rawValue)\(hasWords ? ": \(words.markdown.prefix(60))" : "")\(more)"
                case .commits(let commits): return "commits \(item.event.actor.login) \(commits.map { String($0.id.prefix(7)) }.joined(separator: " "))"
                default: return "\(kind) \(item.event.actor.login)"
                }
            }
        }
        let stand = page.pull.map { PullRequestStand(page, $0) }
        let (rows, hidden) = page.fileRows
        return [
            "number": page.number, "title": page.pull?.title ?? "", "state": page.pull?.state.rawValue ?? "", "review": page.pull?.review.rawValue ?? "", "has": page.details != nil,
            "reading": page.isReading, "problem": page.problem.map { "\($0)" } ?? "", "readAt": page.readAt?.timeIntervalSince1970 ?? 0,
            "partial": page.details?.isPartial ?? false, "side": page.side.rawValue, "filter": page.filter.rawValue, "comments": page.commentCount,
            "unresolved": page.unresolvedCount, "entries": page.entries.map(line), "new": page.newCount, "seenNew": page.hasSeenNew,
            "texts": page.texts.count, "pictures": HostingImages.shared.debugNames, "stand": stand.map { [$0.title, $0.detail, $0.step.map { "\($0)" } ?? ""] } ?? [],
            "standMark": stand.map { "\($0.mark)" } ?? "",
            "files": page.files.map { "\($0.letter) \($0.path) +\($0.additions) -\($0.deletions)\($0.isViewed ? " viewed" : "") \($0.unresolved)/\($0.threads)" },
            "rows": rows.map { row in
                switch row {
                case .folder(let folder): return "\(folder.isFolded ? ">" : "v") \(folder.path) \(folder.count) \(folder.viewed)"
                case .file(let file): return file.path
                }
            },
            "hiddenFiles": hidden, "file": page.currentFile ?? "", "commit": page.commit ?? "", "changes": "\(page.changesStage)",
            "changed": page.changes?.files.map { "\($0.letter) \($0.path) +\($0.additions) -\($0.deletions)" } ?? [],
            "places": page.threadPlaces.mapValues { places in
                ["file": places.onFile.map(\.id), "outdated": places.outdated.map(\.id),
                 "lines": places.onLines.flatMap { place, threads in threads.map { "\(place.side.rawValue)\(place.line) \($0.id)" } }.sorted()]
            },
            "folded": page.files.filter(page.isFolded).map(\.path), "threads": page.details?.threads.map(\.id) ?? [],
            "notice": page.pulls.flatMap { pulls in pulls.source.flatMap { PullRequestNotice(pulls: pulls, source: $0, page: page) } }?.title ?? "",
            "writing": writingDump(page), "localBranch": page.localBranch ?? "", "isCheckedOut": page.isCheckedOut, "branchName": page.branchName,
            "conflicts": page.conflicts ?? [], "checkingOut": page.isCheckingOut,
        ]
    }

    /// Types into the token field of the sheet over the window, in place of what's there, and presses Return.
    private func typeToken(_ token: String) {
        func secureField(in view: NSView) -> NSSecureTextField? {
            (view as? NSSecureTextField) ?? view.subviews.lazy.compactMap(secureField).first
        }
        guard let sheet = controller?.window?.attachedSheet, let field = sheet.contentView.flatMap(secureField) else { return }
        sheet.makeFirstResponder(field)
        field.selectText(nil)
        (field.currentEditor() as? NSTextView)?.insertText(token, replacementRange: NSRange(location: NSNotFound, length: 0))
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: sheet.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36) else { return }
        sheet.sendEvent(event)
    }

    func pullRequestsDump(_ window: WindowModel?) -> [String: Any] {
        guard let window, let tab = window.activeTab else { return [:] }
        let repository = app.repository(for: tab.path)
        let pulls = repository.pullRequests
        func line(_ pull: PullRequest) -> [String: Any] {
            ["n": pull.number, "title": pull.title, "standing": pull.standing.rawValue, "review": pull.review.rawValue, "checks": pull.checksTitle,
             "yours": pull.isYours, "reviewers": pull.reviewers.map { "\($0.person.login) \($0.verdict.rawValue)" }]
        }
        let notice = pulls.source.flatMap { PullRequestNotice(pulls: pulls, source: $0) }
        return [
            "source": pulls.source?.fullName ?? "", "host": pulls.source?.host ?? "", "sources": pulls.sources.map(pulls.title), "stage": "\(pulls.stage)",
            "problem": pulls.problem.map { "\($0)" } ?? "", "reading": pulls.isReading, "readingMore": pulls.isReadingMore,
            "readAt": pulls.readAt?.timeIntervalSince1970 ?? 0,
            "filter": pulls.filter.rawValue, "closed": pulls.showsClosed, "query": pulls.query, "oldest": pulls.oldestFirst,
            "counts": Dictionary(uniqueKeysWithValues: PullRequestsModel.Filter.allCases.map { ($0.rawValue, pulls.count($0) ?? -1) }),
            "closedCounts": Dictionary(uniqueKeysWithValues: PullRequestsModel.Filter.allCases.map { ($0.rawValue, pulls.count($0, closed: true) ?? -1) }),
            "sidebar": pulls.openRows(matching: repository.sidebar.filter.trimmingCharacters(in: .whitespaces)).map(\.number),
            "rows": pulls.rows.map(line), "recentlyClosed": pulls.recentlyClosed.map(\.number),
            "byBranch": pulls.byBranch.mapValues { "\($0.number) \($0.standing.rawValue)" }, "byRemoteBranch": pulls.byRemoteBranch.mapValues(\.number),
            "current": pulls.current?.number ?? 0, "closedMore": pulls.closed?.next != nil, "more": pulls.list?.open.next != nil,
            "newPages": repository.refs.localBranches.reduce(into: [String: String]()) { $0[$1.name] = repository.newPullRequestPage(from: $1.name)?.absoluteString },
            "unmerged": pulls.unmerged.map { "\($0.branch) \($0.count) \($0.base)" } ?? "",
            "page": pulls.shownPage.map(pageDump) ?? NSNull(),
            "notice": notice.map { ["title": $0.title, "short": $0.short, "actions": $0.actions.map(\.title)] as [String: Any] } ?? NSNull(),
            // The sheet over the window is up (it goes after `signingIn` does).
            "signingIn": pulls.isSigningIn, "sheet": controller?.window?.attachedSheet != nil, "accounts": HostingAccount.all.map(\.id),
            "browser": ["available": GitHubSignIns.shared.app != nil, "waiting": BrowserSignIn.shared.isWaiting,
                        "page": BrowserSignIn.shared.page?.absoluteString ?? "", "failure": BrowserSignIn.shared.failure ?? "",
                        "count": BrowserSignIn.shared.count, "accounts": HostingAccount.all.filter(\.usesBrowser).map(\.login)] as [String: Any],
        ]
    }
}
#endif
