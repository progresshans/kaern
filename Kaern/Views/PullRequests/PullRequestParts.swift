import KaernKit
import SwiftUI

// MARK: - How a pull request is shown

extension PullRequest.Standing {
    var icon: SVGIcon {
        switch self {
        case .ready: Icons.prReady
        case .waiting: Icons.prWaiting
        case .draft: Icons.prDraft
        case .failing, .closed: Icons.prStopped
        case .merged: Icons.prMerged
        }
    }

    /// Red: something is wrong with it. Orange: it waits. Green: nothing is in its way. Purple and gray: it's over.
    var color: Color {
        switch self {
        case .ready: K.ok
        case .waiting: K.warn
        case .failing: K.err
        case .merged: K.merged
        case .draft, .closed: K.label2
        }
    }

    var title: String {
        switch self {
        case .ready: "Ready"
        case .waiting: "Waiting"
        case .failing: "Needs work"
        case .merged: "Merged"
        case .draft: "Draft"
        case .closed: "Closed"
        }
    }
}

extension ReviewSummary {
    var title: String {
        switch self {
        case .waitingOnYou: "Waiting on you"
        case .changesRequested: "Changes requested"
        case .approved: "Approved"
        case .waitingForReview: "Waiting for review"
        case .commented: "Commented"
        case .noReviews: "No reviews"
        }
    }

    /// With a dot in it, when it's something to act on or good news.
    var color: Color? {
        switch self {
        case .waitingOnYou: K.warn
        case .changesRequested: K.err
        case .approved: K.ok
        case .waitingForReview, .commented, .noReviews: nil
        }
    }
}

extension HostingPerson {
    var initials: String {
        let words = displayName.split { $0 == " " || $0 == "-" || $0 == "_" || $0 == "." }
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }
}

extension PullRequest {
    /// "You" for your own.
    var authorTitle: String { isYours ? "You" : author.displayName }

    /// "opened 3 hours ago by Sungho Lee". For one that's over, when that was: GitHub's list doesn't say who did it.
    func timeline(now: Date) -> String {
        switch state {
        case .open: "opened \(Formatters.shortRelative(created, now: now)) by \(authorTitle)"
        case .merged: "by \(authorTitle) · merged \(Formatters.shortRelative(ended ?? updated, now: now))"
        case .closed: "by \(authorTitle) · closed \(Formatters.shortRelative(ended ?? updated, now: now))"
        }
    }

    /// Where it stands in a few words, for a menu or a tooltip: what's wrong first, then what it waits for.
    var line: String {
        switch state {
        case .merged: return "Merged"
        case .closed: return "Closed"
        case .open: break
        }
        if review == .changesRequested { return "Changes requested" }
        if let failed = checks?.failed, failed > 0 { return Formatters.count(failed, "failing check", "failing checks") }
        if (checks?.pending ?? 0) > 0 { return "Checks running" }
        if waitsOnYou { return "Waiting on your review" }
        if isDraft { return "Draft" }
        return review == .approved ? "Approved" : standing == .ready ? "Ready to merge" : "Waiting for reviews"
    }

    /// "Pull request #15 · Checks running", for a tooltip and VoiceOver. (A text by itself: a number that SwiftUI puts into one of
    /// its own gets a comma from 1,000 on. That's why the others say `verbatim`.)
    var spoken: String { "Pull request #\(number) · \(line)" }

    var checksTitle: String {
        guard let checks else { return "unknown" }
        if checks.total == 0 { return "none" }
        if checks.failed > 0 { return "\(checks.failed) failing" }
        return "\(checks.passed) of \(checks.total)" + (checks.pending > 0 ? " done" : " passed")
    }

    /// Everything a row may cut short.
    var tooltip: String {
        "#\(number) \(title)\n\(headLabel) → \(baseBranch)\n\(timeline(now: .now))\nChecks: \(checksTitle) · Review: \(review.title)"
    }
}

/// `.qchip`: what an open pull request is besides open — your review is asked for, a draft, from a fork.
struct PullRequestChip: View {
    private enum Kind {
        case review, draft, fork
    }

    private let kind: Kind

    init?(_ pull: PullRequest) {
        guard pull.isOpen else { return nil }
        if pull.waitsOnYou { kind = .review } else if pull.isDraft { kind = .draft } else if pull.isFromFork { kind = .fork } else { return nil }
    }

    var body: some View {
        Text(kind == .review ? "Review" : kind == .draft ? "Draft" : "Fork")
            .font(.system(size: z(10), weight: .bold))
            .foregroundStyle(kind == .review ? K.mod : kind == .draft ? K.label2 : K.accentText)
            .padding(.horizontal, z(5))
            .frame(height: z(15))
            .background {
                let shape = RoundedRectangle(cornerRadius: z(4), style: .continuous)
                if kind == .fork { shape.strokeBorder(K.accent, lineWidth: 1) } else { shape.fill(kind == .review ? K.modBg : K.chip2) }
            }
            .fixedSize()
    }
}

/// "✓ 4 of 4", "● 2 of 4" while some still run, "✕ 1 failing".
struct PullRequestChecksLabel: View {
    let checks: ChecksSummary?

    var body: some View {
        if let checks, checks.total > 0 {
            HStack(spacing: z(4)) {
                if checks.failed > 0 {
                    Icon(Icons.close, size: 10)
                } else if checks.pending > 0 {
                    Circle().frame(width: z(7), height: z(7)).frame(width: z(10))
                } else {
                    Icon(Icons.checkSmall, size: 11)
                }
                Text(checks.failed > 0 ? "\(checks.failed) failing" : "\(checks.passed) of \(checks.total)")
                    .font(KFont.weighted(11.5, 0.35))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(checks.failed > 0 ? K.err : checks.pending > 0 ? K.warn : K.ok)
        } else {
            Text("–")
                .font(.system(size: z(11.5)))
                .foregroundStyle(K.label3)
                .help(checks == nil ? "Checks unavailable. Verify on GitHub." : "No checks")
                .accessibilityLabel(checks == nil ? "Checks unknown" : "No checks")
        }
    }
}

struct PullRequestReviewLabel: View {
    let review: ReviewSummary

    var body: some View {
        HStack(spacing: z(6)) {
            if review.color != nil { Circle().frame(width: z(7), height: z(7)) }
            Text(review.title).font(KFont.weighted(11.5, 0.35)).lineLimit(1)
        }
        .foregroundStyle(review.color ?? K.label2)
    }
}

/// `.lav`: who reviews, two of them and how many more there are.
struct PullRequestReviewers: View {
    let reviewers: [PullRequest.Reviewer]
    let viewer: String

    var body: some View {
        HStack(spacing: z(3)) {
            ForEach(reviewers.prefix(2), id: \.person.login) { reviewer in
                Text(reviewer.person.initials)
                    .font(.system(size: z(8.5), weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: z(20), height: z(20))
                    .background(Circle().fill(AvatarPalette.color(for: reviewer.person.login)))
                    .help(line(reviewer))
                    .accessibilityLabel(line(reviewer))
            }
            if reviewers.count > 2 {
                Text("+\(reviewers.count - 2)")
                    .font(.system(size: z(10.5), weight: .semibold))
                    .foregroundStyle(K.label2)
                    .help(reviewers.dropFirst(2).map(line).joined(separator: "\n"))
            }
        }
    }

    private func line(_ reviewer: PullRequest.Reviewer) -> String {
        let name = reviewer.person.login == viewer ? "You" : reviewer.person.displayName
        return switch reviewer.verdict {
        case .requested: "\(name) · asked to review"
        case .approved: "\(name) · approved"
        case .changesRequested: "\(name) · changes requested"
        case .commented: "\(name) · commented"
        }
    }
}

// MARK: - Segments

/// `.qseg`: a segmented control whose choices say how many they show. `fills`: as wide as its column, each segment its
/// text and an equal share of the room, so neither end looks tight. Else as wide as its texts.
struct CountSegments<Value: Hashable>: View {
    struct Choice {
        var value: Value
        var title: String
        /// `nil`: not known.
        var count: Int?
        var help = ""
    }

    let choices: [Choice]
    @Binding var selection: Value
    let label: String
    var fills = false

    var body: some View {
        Group {
            if fills {
                EqualShares(spacing: z(2)) { segments }
            } else {
                HStack(spacing: z(2)) { segments }.fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(height: z(22))
        .padding(z(2))
        .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.segments))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var segments: some View {
        ForEach(choices, id: \.value) { choice in
            let isOn = selection == choice.value
            Button { selection = choice.value } label: {
                HStack(spacing: z(4)) {
                    Text(choice.title).font(.system(size: z(12), weight: .semibold))
                    if let count = choice.count {
                        Text(count.formatted()).font(.system(size: z(12), weight: .medium)).monospacedDigit()
                    }
                }
                .lineLimit(1)
                .foregroundStyle(isOn ? K.label : K.label2)
                .padding(.horizontal, z(fills ? 4 : 10))
                .frame(maxWidth: fills ? .infinity : nil, maxHeight: .infinity)
                .background {
                    if isOn {
                        RoundedRectangle(cornerRadius: z(6), style: .continuous)
                            .fill(K.control)
                            .shadow(color: K.shadowCtl, radius: 0.75, y: 0.5)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(choice.help)
            .accessibilityLabel(choice.title + (choice.count.map { ", \($0)" } ?? ""))
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

/// Views side by side over the whole width: each as wide as it wants to be, plus the same part of what's left (or less, in
/// proportion, when there isn't room for all).
private struct EqualShares: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let all = ideal.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(subviews.count - 1, 0))
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? all
        return CGSize(width: width, height: proposal.height ?? ideal.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let wanted = ideal.reduce(0, +)
        let room = max(0, bounds.width - spacing * CGFloat(subviews.count - 1))
        var x = bounds.minX
        for (subview, width) in zip(subviews, ideal) {
            let share = room >= wanted ? width + (room - wanted) / CGFloat(subviews.count) : width * room / max(wanted, 1)
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: share, height: bounds.height))
            x += share + spacing
        }
    }
}

/// All · Mine · Review, the same choice in the sidebar and over the list.
struct PullRequestSegments: View {
    @Bindable var pulls: PullRequestsModel
    /// The numbers of the closed ones.
    var isClosed = false
    var fills = false

    var body: some View {
        CountSegments(choices: [
            .init(value: .all, title: "All", count: pulls.count(.all, closed: isClosed), help: isClosed ? "Every closed pull request" : "Every open pull request"),
            .init(value: .mine, title: "Mine", count: pulls.count(.mine, closed: isClosed), help: "Yours"),
            .init(value: .review, title: "Review", count: pulls.count(.review, closed: isClosed), help: "Waiting on your review"),
        ], selection: $pulls.filter, label: "Show pull requests", fills: fills)
    }
}

// MARK: - What's in the way

/// Why there is no list, or only the one from before, and what to do about it: in the list's place (the whole page), over
/// it (one line), and in the sidebar's section (one sentence and a button).
struct PullRequestNotice {
    struct Action: Identifiable {
        var title: String
        var isMain = false
        var run: () -> Void
        var id: String { title }
    }

    enum Kind {
        case signIn, waiting, key, limit, offline, away
    }

    var kind: Kind
    var title: String
    var text: String
    /// Small print under the buttons.
    var note: String?
    /// Why signing in just came to nothing.
    var failure: String?
    var actions: [Action] = []
    /// The sidebar's sentence and button.
    var short: String
    var shortAction: Action?

    /// The kind as an icon, its lines `width` wide.
    func icon(_ width: CGFloat) -> SVGIcon {
        switch kind {
        case .signIn, .waiting: Icons.pullRequest(width)
        case .key: Icons.key(width)
        case .limit: Icons.clock(width)
        case .offline, .away: Icons.cloudOff(width)
        }
    }

    /// `nil`: nothing is in the way. `page`: of this pull request, not the list.
    init?(pulls: PullRequestsModel, source: GitHubRepositoryName, page: OpenPullRequest? = nil) {
        let service = source.host == "github.com" ? "GitHub" : source.host
        let name = source.fullName
        let problem = page.map(\.problem) ?? pulls.problem
        let accounts = GitHubAccess.accounts(for: source)
        let usesBrowser = (accounts.first { $0.login == pulls.login } ?? accounts.first)?.usesBrowser == true
        let browser = BrowserSignIn.shared, canUseBrowser = GitHubSignIns.shared.canSignIn(to: source.host)
        // The sheet has both ways to sign in.
        let signIn = { pulls.isSigningIn = true }
        let withBrowser = Action(title: "Sign In with Browser…", isMain: true) { browser.start() }
        let withToken = Action(title: "Use a Token…", run: signIn)
        let showList = Action(title: "Show") { pulls.showList() }
        let tryAgain = Action(title: "Try Again", isMain: true) { if let page { page.refresh() } else { pulls.refresh() } }
        func tokenPage(fineGrained: Bool) -> URL? {
            URL(string: "https://\(source.host)/settings/" + (fineGrained ? "personal-access-tokens" : "tokens"))
        }

        if browser.isWaiting, canUseBrowser, !pulls.isSignedIn || problem == .signInTurnedDown || problem?.isRefusal == true {
            kind = .waiting
            title = "Waiting for \(service)…"
            text = "Finish in your browser. Kaern picks it up by itself."
            let cancel = Action(title: "Cancel") { browser.cancel() }
            actions = [Action(title: "Open the Page Again") { browser.openAgain() }, cancel]
            short = "Waiting for \(service) in your browser…"
            shortAction = cancel
            return
        }
        failure = canUseBrowser ? browser.failure : nil

        switch (pulls.isSignedIn, problem) {
        case (false, _):
            kind = .signIn
            title = "Sign in to \(service) to see pull requests"
            text = "Read the conversation and the changes, comment on lines, and send reviews for \(name) without leaving Kaern."
            short = "Sign in to \(service) to see the pull requests of this repository."
            if canUseBrowser {
                actions = [withBrowser, withToken]
                note = "You sign in on github.com, so Kaern never sees your password. The token stays in your Keychain."
                shortAction = Action(title: "Sign In…", isMain: true) {
                    // The list's page says the rest.
                    pulls.showList()
                    browser.start()
                }
            } else {
                actions = [Action(title: "Sign In…", isMain: true, run: signIn)]
                note = "You sign in with a token you make on \(service). It stays in your Keychain."
                shortAction = actions.first
            }
        case (_, .signInTurnedDown?):
            kind = .key
            title = "\(service) turned down the saved sign-in"
            text = (usesBrowser ? "It was taken back on \(service), or Kaern wasn’t used for six months." : "The token expired, or it was deleted on \(service).")
                + " Sign in again to see the pull requests of \(name)."
            actions = [Action(title: "Sign In Again…", isMain: true, run: usesBrowser && canUseBrowser ? withBrowser.run : signIn)]
            short = "\(service) turned down the saved sign-in."
            shortAction = actions.first
        case (_, .noPermission(let fineGrained)?) where !usesBrowser:
            kind = .signIn
            title = "Your token can’t read pull requests"
            text = "The token saved for \(source.host) works for fetch and push, but it has no access to pull requests. "
                + (canUseBrowser ? "Sign in with the browser, or give the token that permission." : "Sign in with another one, or give it that permission.")
            note = "Fetch and push keep working as before."
            actions = [canUseBrowser ? withBrowser : Action(title: "Use Another Token…", isMain: true, run: signIn),
                       Action(title: "Edit the Token on \(service)…") { pulls.openPage(tokenPage(fineGrained: fineGrained)) }]
            short = "Your token can’t read pull requests."
            shortAction = showList
        case (_, .notFound?), (_, .noPermission?):
            kind = .signIn
            title = "\(service) doesn’t show \(name) to this account"
            text = "It may be private, renamed or deleted" + (usesBrowser ? "." : ", or your token wasn’t given access to it.")
            actions = [Action(title: canUseBrowser ? "Use Another Account…" : "Use Another Token…", isMain: true, run: signIn),
                       Action(title: "Open on \(service)") { pulls.openPage(source.pullRequestsPage) }]
            short = "\(service) doesn’t show this repository to your account."
            shortAction = showList
        case (_, .organizationApproval?) where usesBrowser:
            kind = .signIn
            title = "This organization hasn’t approved Kaern yet"
            text = "You’re signed in, but the owners of an organization decide which apps can open its private repositories. Ask them to approve Kaern. Your other repositories already work."
            note = "Kaern looks again when you come back to this window."
            actions = [Action(title: "Request Approval on \(service)…", isMain: true) { pulls.openPage(GitHubSignIns.shared.app?.settingsPage) }, withToken]
            short = "This organization hasn’t approved Kaern yet."
            shortAction = showList
        case (_, .organizationApproval?):
            kind = .signIn
            title = "This organization hasn’t approved the app"
            text = "The owners of an organization decide which apps can open its repositories, and the app your token is from isn’t one of them. A personal access token works too."
            actions = [Action(title: "Use Another Token…", isMain: true, run: signIn)]
            short = "This organization hasn’t approved the app your token is from."
            shortAction = showList
        case (_, .singleSignOn(let page)?):
            kind = .signIn
            title = "This organization wants its own sign-on"
            text = "Your \(usesBrowser ? "sign-in" : "token") has to be authorized for the organization’s single sign-on before it can open \(name)."
            note = "Kaern looks again when you come back to this window."
            let settings = usesBrowser ? GitHubSignIns.shared.app?.settingsPage : tokenPage(fineGrained: false)
            actions = [Action(title: "Authorize on \(service)…", isMain: true) { pulls.openPage(page ?? settings) }]
            short = "This organization wants its own sign-on."
            shortAction = showList
        case (_, .limit(let until)?):
            kind = .limit
            title = "\(service)’s limit for this hour is used up"
            text = until.map { "Kaern goes on by itself at \(Formatters.time($0))." } ?? "Kaern tries again by itself."
            short = title + ". " + text
        case (_, .unreachable?) where AutoFetcher.shared.isOnline:
            kind = .away
            title = "Couldn’t reach \(source.host)"
            text = "Check the connection or VPN, then try again."
            actions = [tryAgain]
            short = title + "."
            shortAction = Action(title: tryAgain.title, run: tryAgain.run)
        case (_, .failed(let message)?):
            kind = .away
            title = "\(service) didn’t give the pull requests"
            text = message.prefix(1).uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
            actions = [tryAgain]
            short = title + "."
            shortAction = Action(title: tryAgain.title, run: tryAgain.run)
        default:
            guard !AutoFetcher.shared.isOnline else { return nil }
            kind = .offline
            title = "You’re offline"
            text = "The pull requests of \(name) show up here once you’re connected."
            actions = [tryAgain]
            short = title + "."
            shortAction = Action(title: tryAgain.title, run: tryAgain.run)
        }
    }
}

extension PullRequestNotice {
    /// Where the page of a pull request would be that was never opened: Kaern has nothing of it to show.
    func forPage(_ number: Int, tryAgain: @escaping () -> Void, showList: @escaping () -> Void) -> PullRequestNotice {
        switch kind {
        case .signIn, .waiting, .key: return self
        case .limit, .offline, .away: break
        }
        var notice = self
        notice.title = "This pull request isn’t on your Mac yet"
        notice.text = title + ". Kaern keeps the ones you’ve opened; #\(number) loads as soon as it can ask GitHub again."
        notice.note = nil
        notice.actions = [Action(title: "Try Again", isMain: true, run: tryAgain), Action(title: "Back to Pull Requests", run: showList)]
        return notice
    }
}

/// The sign-in sheet over the window, for the repository's server. The list is there once it closes.
struct PullRequestSignIn: ViewModifier {
    @Bindable var pulls: PullRequestsModel

    func body(content: Content) -> some View {
        content.sheet(isPresented: $pulls.isSigningIn) {
            SignInSheet(initialHost: pulls.source?.host ?? "github.com")
                .environment(AppModel.shared)
        }
    }
}

/// `.qmsg`: the notice in the sidebar's section.
struct PullRequestNoticeBox: View {
    let notice: PullRequestNotice

    var body: some View {
        VStack(alignment: .leading, spacing: z(8)) {
            Text(notice.short)
                .font(.system(size: z(12)))
                .lineSpacing(z(1.5))
                .foregroundStyle(K.label2)
                .fixedSize(horizontal: false, vertical: true)
            if let action = notice.shortAction {
                if action.isMain {
                    PrimaryButton(title: action.title, action: action.run)
                } else {
                    GhostButton(title: action.title, action: action.run)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, z(10))
        .padding(.vertical, z(9))
        .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.hover))
        .padding(.top, z(2))
        .padding(.bottom, z(6))
    }
}

/// `.nband`: the notice over a list from before, with the time it's from and the one thing to do.
struct PullRequestNoticeBand: View {
    let notice: PullRequestNotice
    let readAt: Date?
    /// Over a pull request's page, not the list.
    var isPage = false

    var body: some View {
        HStack(spacing: z(8)) {
            Group {
                if notice.kind == .waiting {
                    Spinner(size: 14)
                } else {
                    Icon(notice.icon(1.5), size: 15).foregroundStyle(notice.kind == .key ? K.mod : K.label2)
                }
            }
            .frame(width: z(16))
            Text("\(Text(notice.title + (notice.title.hasSuffix("…") ? "" : ".")).font(KFont.weighted(12.5, 0.35)).foregroundStyle(K.label)) \(Text(text))")
                .font(.system(size: z(12.5)))
                .foregroundStyle(K.label2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ForEach(notice.kind == .waiting ? notice.actions : Array(notice.actions.prefix(1))) { action in
                GhostButton(title: action.title, action: action.run)
            }
        }
        .padding(EdgeInsets(top: z(5), leading: z(16), bottom: z(5), trailing: z(12)))
        .frame(minHeight: z(36))
        .background(notice.kind == .key ? K.modBg : K.alt)
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private var text: String {
        let from = readAt.map { isPage ? "This is from \(Self.time($0)). What you write stays as a draft." : "This list is from \(Self.time($0))." } ?? ""
        return switch notice.kind {
        case .limit: notice.text + " " + from
        case .away: from + " " + notice.text
        case .waiting: notice.text
        case .signIn, .key, .offline: from
        }
    }

    /// "2:10 PM", "yesterday at 2:10 PM".
    private static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? Formatters.time(date) : Formatters.closedAt(date)
    }
}
