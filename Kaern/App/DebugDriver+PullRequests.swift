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
        case "open": Int(rest).flatMap(pulls.pullRequest).map(pulls.open)
        case "choose": pulls.sources.first { $0.fullName == rest }.map(pulls.choose)
        case "signIn": pulls.isSigningIn = rest != "off"
        case "token": typeToken(rest)
        case "signOut": HostingAccount.all = HostingAccount.all.filter { $0.login != rest }
        case "front": pulls.appBecameActive()
        case "online": AutoFetcher.shared.debugSetOnline(rest != "off")
        default: break
        }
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
            "notice": notice.map { ["title": $0.title, "short": $0.short, "actions": $0.actions.map(\.title)] as [String: Any] } ?? NSNull(),
            // The sheet over the window is up (it goes after `signingIn` does).
            "signingIn": pulls.isSigningIn, "sheet": controller?.window?.attachedSheet != nil, "accounts": HostingAccount.all.map(\.id),
        ]
    }
}
#endif
