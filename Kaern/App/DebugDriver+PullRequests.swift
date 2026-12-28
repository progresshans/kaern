#if DEBUG
import AppKit
import KaernKit

/// Debug commands for pull requests (the sidebar's section and the list), and what `dump` says about them. GitHub is
/// the stand-in a check runs (`-KaernGitHubAPI`, `checks/github.py`).
extension DebugDriver {
    static let pullRequestCommands: Set<String> = ["pulls"]

    /// pulls list | leave | filter all|mine|review | closed on|off | query [text] | oldest on|off | more | refresh |
    /// open <n> | choose <owner/name> | signIn | token <text> (typed into the sign-in sheet, then Return) | signOut <login> |
    /// front (Kaern comes to the front) | online on|off
    ///
    /// On the page of the one that's open: side conversation|changes | show all|unresolved|mine | new (the pill) | file <path> |
    /// step <n> (‹ › in the bar) | arrow <n> (in the list) | commit <id>|all | thread <id> (its place in the changes) |
    /// unfold <thread> | fold <path> | outdated <path> | files <text> (the filter) | hideViewed on|off | reload | link <address>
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
        case "choose": pulls.sources.first { $0.fullName == rest }.map(pulls.choose)
        case "signIn": pulls.isSigningIn = rest != "off"
        case "token": typeToken(rest)
        case "signOut": HostingAccount.all = HostingAccount.all.filter { $0.login != rest }
        case "front": pulls.appBecameActive()
        case "side", "show", "new", "file", "step", "arrow", "commit", "thread", "unfold", "fold", "outdated", "files", "hideViewed", "reload", "link":
            if let page = pulls.shownPage { onPage(page, args.first ?? "", rest) }
        case "online": AutoFetcher.shared.debugSetOnline(rest != "off")
        default: break
        }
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
        let stand = page.pull.map { PullRequestStand($0, page.details, files: page.files) }
        let (rows, hidden) = page.fileRows
        return [
            "number": page.number, "title": page.pull?.title ?? "", "state": page.pull?.state.rawValue ?? "", "has": page.details != nil,
            "reading": page.isReading, "problem": page.problem.map { "\($0)" } ?? "", "readAt": page.readAt?.timeIntervalSince1970 ?? 0,
            "partial": page.details?.isPartial ?? false, "side": page.side.rawValue, "filter": page.filter.rawValue, "comments": page.commentCount,
            "unresolved": page.unresolvedCount, "entries": page.entries.map(line), "new": page.newCount, "seenNew": page.hasSeenNew,
            "texts": page.texts.count, "stand": stand.map { [$0.title, $0.detail, $0.step.map { "\($0)" } ?? ""] } ?? [],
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
            "source": pulls.source?.fullName ?? "", "sources": pulls.sources.map(\.fullName), "stage": "\(pulls.stage)",
            "problem": pulls.problem.map { "\($0)" } ?? "", "reading": pulls.isReading, "readingMore": pulls.isReadingMore,
            "readAt": pulls.readAt?.timeIntervalSince1970 ?? 0,
            "filter": pulls.filter.rawValue, "closed": pulls.showsClosed, "query": pulls.query, "oldest": pulls.oldestFirst,
            "counts": Dictionary(uniqueKeysWithValues: PullRequestsModel.Filter.allCases.map { ($0.rawValue, pulls.count($0) ?? -1) }),
            "closedCounts": Dictionary(uniqueKeysWithValues: PullRequestsModel.Filter.allCases.map { ($0.rawValue, pulls.count($0, closed: true) ?? -1) }),
            "sidebar": pulls.openRows(matching: repository.sidebar.filter.trimmingCharacters(in: .whitespaces)).map(\.number),
            "rows": pulls.rows.map(line), "recentlyClosed": pulls.recentlyClosed.map(\.number),
            "current": pulls.current?.number ?? 0, "more": pulls.list?.open.next != nil,
            "unmerged": pulls.unmerged.map { "\($0.branch) \($0.count) \($0.base)" } ?? "",
            "page": pulls.shownPage.map(pageDump) ?? NSNull(),
            "notice": notice.map { ["title": $0.title, "short": $0.short, "actions": $0.actions.map(\.title)] as [String: Any] } ?? NSNull(),
            // The sheet over the window is up (it goes after `signingIn` does).
            "signingIn": pulls.isSigningIn, "sheet": controller?.window?.attachedSheet != nil, "accounts": HostingAccount.all.map(\.id),
        ]
    }
}
#endif
