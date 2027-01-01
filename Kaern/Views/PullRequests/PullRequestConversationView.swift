import KaernKit
import SwiftUI

/// The conversation of a pull request: its description on its own at the top, then what happened, along a line down the left,
/// with All · Unresolved · Mine over it that stays in sight.
struct PullRequestConversationView: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let details: PullRequestDetails

    var body: some View {
        // A page that opens (again) starts at its description.
        ConversationLines(repository: repository, page: page, details: details).id("\(page.number) \(page.visit)")
            .overlay(alignment: .bottom) {
                if page.newCount > 0, !page.hasSeenNew { pill }
            }
            .diffSettings()
    }

    private var pill: some View {
        Button {
            page.hasSeenNew = true
            page.newRequest += 1
        } label: {
            HStack(spacing: z(6)) {
                Text(Formatters.count(page.newCount, "new comment", "new comments"))
                Image(systemName: "arrow.down").font(.system(size: z(10.5), weight: .bold))
            }
            .font(KFont.weighted(12, 0.35))
            .foregroundStyle(.white)
            .padding(.horizontal, z(13))
            .frame(height: z(30))
            .background(Capsule().fill(K.accent).shadow(color: .black.opacity(0.22), radius: z(5), y: z(3)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.bottom, z(14))
        .transition(.opacity)
    }
}

/// All of it, in a stack that isn't lazy: with lines as different in height as these, a lazy one gets the place of its end wrong
/// and shows nothing there (macOS 27; half of the lists made at random do), and the box someone writes in would go when it's
/// scrolled away. So a long conversation shows its beginning and its end with a way to what's between them, and comes a few
/// comments at a time.
private struct ConversationLines: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let details: PullRequestDetails
    /// How much of what shows is there, in comments: what a window holds at once, and a few more with every frame.
    @State private var made = ConversationLines.step * 2
    /// How much was asked for of what a long one leaves out, in comments.
    @State private var asked = 0

    private static let step = 6
    /// How many comments of its beginning, and of its end, a long one shows.
    private static let part = 40

    /// What a line weighs: the comments in it, and one for itself.
    private static func weight(_ entry: OpenPullRequest.Entry, _ page: OpenPullRequest) -> Int {
        guard case .item(_, let threads, _) = entry.content else { return 1 }
        return threads.prefix(ReviewThreads.first).reduce(1) { $0 + ($1.isResolved && !page.unfoldedThreads.contains($1.id) ? 0 : min($1.comments.count, PullRequestThreadView.most)) }
    }

    /// The lines that show: the first ones, and the last ones after the `hidden` between them.
    private struct Shown {
        var first: ArraySlice<OpenPullRequest.Entry>
        var hidden = 0
        var last: ArraySlice<OpenPullRequest.Entry> = []
        /// All of it is made.
        var isWhole = true
    }

    private func shown(_ entries: [OpenPullRequest.Entry]) -> Shown {
        let weights = entries.map { Self.weight($0, page) }
        func reach(_ budget: Int, _ order: some Sequence<Int>) -> Int {
            var sum = 0, count = 0
            for index in order {
                sum += weights[index]
                count += 1
                if sum >= budget { break }
            }
            return count
        }
        var first = reach(Self.part + asked, entries.indices), last = entries.count - reach(Self.part, entries.indices.reversed())
        // What's new shows, however much it is. And a handful isn't worth leaving out.
        if let new = page.firstNew.flatMap({ id in entries.firstIndex { $0.id == id } }) { last = min(last, new) }
        if last - first < 5 { (first, last) = (entries.count, entries.count) }
        // Not made yet: the ones at the end.
        let made = reach(made, Array(0 ..< first) + Array(last ..< entries.count)), all = first + entries.count - last
        return Shown(first: entries[0 ..< min(first, made)], hidden: made > first ? last - first : 0, last: made > first ? entries[last ..< (last + made - first)] : [], isWhole: made == all)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                TimelineView(.everyMinute) { _ in
                    content(now: .now)
                        .padding(EdgeInsets(top: z(20), leading: z(24), bottom: 0, trailing: z(24)))
                        .frame(maxWidth: z(850))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .onChange(of: page.newRequest) {
                guard let first = page.firstNew else { return }
                let request = page.newRequest
                made = .max
                Task {
                    // Under the filter, which stays on top.
                    await proxy.bring(first, to: UnitPoint(x: 0, y: 0.09)) { page.newRequest == request }
                }
            }
            .onChange(of: page.endRequest) {
                let request = page.endRequest
                made = .max
                Task { await proxy.bring("end", to: .bottom) { page.endRequest == request } }
            }
            .task(id: shown(page.entries).isWhole) {
                while !shown(page.entries).isWhole {
                    try? await Task.sleep(for: .milliseconds(12))
                    // (By now all of it may be asked for.)
                    guard !Task.isCancelled, made < .max else { return }
                    made += Self.step
                }
            }
        }
    }

    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CommentCard(page: page, comment: details.description, details: details, now: now, isDescription: true)
                .padding(.bottom, z(6))
            filterBar
                // It stays on top while the lines pass under it.
                .visualEffect { bar, place in bar.offset(y: max(0, -place.frame(in: .scrollView).minY)) }
                .zIndex(1)
            let entries = page.entries, shown = shown(entries)
            ForEach(shown.first) { entry in
                line(entry, now: now, isFirst: entry.id == entries.first?.id, isLast: entry.id == entries.last?.id && !details.hasMoreConversation)
            }
            if shown.hidden > 0 { MoreLines(count: shown.hidden) { asked += Self.part } }
            ForEach(shown.last) { entry in line(entry, now: now, isFirst: false, isLast: entry.id == entries.last?.id && !details.hasMoreConversation) }
            if entries.isEmpty, page.filter != .all {
                Text(verbatim: page.filter == .unresolved ? "No unresolved conversations on #\(page.number)." : "You haven’t commented on #\(page.number) yet.")
                    .font(.system(size: z(12.5)))
                    .foregroundStyle(K.label2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, z(28))
            }
            if details.hasMoreConversation {
                HStack(spacing: z(8)) {
                    Spinner(size: 12)
                    Text("Loading the rest of the conversation…").font(.system(size: z(12.5))).foregroundStyle(K.label2)
                }
                .padding(.leading, z(48))
                .padding(.vertical, z(8))
            } else if shown.isWhole {
                CommentComposer(page: page, details: details)
            }
            Color.clear.frame(height: z(24)).id("end")
        }
    }

    // MARK: The filter

    private var filterBar: some View {
        HStack(spacing: z(6)) {
            ForEach(OpenPullRequest.Filter.allCases, id: \.self) { filter in
                FilterCapsule(title: filter == .all ? "All" : filter == .unresolved ? "Unresolved" : "Mine",
                              count: filter == .unresolved ? page.unresolvedCount : 0, isOn: page.filter == filter) { page.filter = filter }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, z(12))
        .padding(.bottom, z(10))
        .background(K.content)
        .padding(.bottom, z(10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }

    private struct FilterCapsule: View {
        let title: String
        let count: Int
        let isOn: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: z(5)) {
                    Text(title)
                    if count > 0 {
                        Text(count.formatted())
                            .font(.system(size: z(10.5), weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, z(5))
                            .frame(minWidth: z(16), minHeight: z(16))
                            .background(Capsule().fill(K.warn))
                    }
                }
                .font(.system(size: z(12), weight: .semibold))
                .foregroundStyle(isOn ? K.accentText : hovering ? K.label : K.label2)
                .padding(.horizontal, z(10))
                .frame(height: z(24))
                .background(Capsule().fill(isOn ? K.accentSoft : .clear))
                .overlay { if !isOn { PillBorder(height: 24) } }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    // MARK: Lines

    private func line(_ entry: OpenPullRequest.Entry, now: Date, isFirst: Bool, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if entry.id == page.firstNew { newLine }
            switch entry.content {
            case .checks(let checks, let date): EventLine(icon: ChecksLine(checks).icon, date: date, now: now) { Text(ChecksLine(checks).text) }
            case .item(let item, let threads, let hasWords): self.item(item, threads: threads, hasWords: hasWords, now: now)
            }
        }
        .padding(.bottom, z(16))
        .background(alignment: .topLeading) {
            K.sep.frame(width: z(2)).padding(.leading, z(53)).padding(.top, isFirst ? z(6) : 0).padding(.bottom, isLast ? z(14) : 0)
        }
    }

    @ViewBuilder
    private func item(_ item: ConversationItem, threads: [ReviewThread], hasWords: Bool, now: Date) -> some View {
        let event = item.event
        let who = details.title(of: event.actor)
        switch event.kind {
        case .comment(let comment):
            CommentCard(page: page, comment: comment, details: details, now: now)
        case .review(let words, let verdict):
            EventLine(icon: Self.icon(verdict), avatar: event.actor, who: who, date: event.date, now: now) {
                Text(Self.text(verdict, item.threads, hasWords: !words.isEmpty))
            } below: {
                if hasWords { ReviewWords(page: page, comment: words) }
                ReviewThreads(repository: repository, page: page, threads: threads, now: now)
            }
        case .commits(let commits):
            EventLine(icon: .plain(Icons.eventCommit), who: who, date: event.date, now: now, gap: 2) {
                Text("added " + Formatters.count(commits.count, "commit", "commits"))
            } below: {
                CommitLines(commits: commits) { page.show(commit: $0) }
            }
        case .merged(let commit, let into):
            EventLine(icon: .filled(Icons.eventMerge, Color(nsColor: K.hex(0x8250df))), who: who, date: event.date, now: now) {
                Text("merged \(commit.map { $0.prefix(7) + " " } ?? "")into \(into.isEmpty ? details.pull.baseBranch : into)")
            }
        case .closed:
            EventLine(icon: .filled(Icons.eventClose, K.err), who: who, date: event.date, now: now) {
                Text(details.pull.state == .closed && event.id == page.lastClosing ? "closed this without merging" : "closed this")
            }
        case .dismissedReview(let reviewer, let message):
            EventLine(icon: .plain(Icons.eventClose), who: who, date: event.date, now: now) {
                Text("dismissed \(reviewer.map { $0.login == details.viewer.login ? "your" : "\($0.displayName)’s" } ?? "a") review" + (message.map { ": “\($0)”" } ?? ""))
            }
        default:
            let (icon, text) = Self.plain(event, details)
            EventLine(icon: .plain(icon), who: who, date: event.date, now: now) { Text(text) }
        }
    }

    private static func icon(_ verdict: TimelineEvent.Verdict) -> EventIcon {
        switch verdict {
        case .approved: .filled(Icons.eventCheck, K.ok)
        case .changesRequested: .filled(Icons.eventChanges, K.err)
        case .commented, .dismissed: .plain(Icons.eventComment)
        }
    }

    private static func text(_ verdict: TimelineEvent.Verdict, _ threads: [ReviewThread], hasWords: Bool) -> String {
        switch verdict {
        case .approved: return "approved these changes"
        case .changesRequested: return "requested changes"
        case .dismissed: return "reviewed · dismissed since"
        case .commented: break
        }
        guard !hasWords, threads.count == 1, let thread = threads.first else { return "reviewed" }
        if thread.isOnFile { return "commented on a file" }
        let first = thread.originalFirstLine ?? thread.originalLine
        return first == thread.originalLine ? "commented on a line" : "commented on lines"
    }

    /// The events that are only a sentence.
    private static func plain(_ event: TimelineEvent, _ details: PullRequestDetails) -> (SVGIcon, String) {
        switch event.kind {
        case .forcePushed(let from, let to):
            let commits = [from.map { "from \($0.prefix(7))" }, to.map { "to \($0.prefix(7))" }].compactMap(\.self)
            return (Icons.eventPush, (["force-pushed"] + commits).joined(separator: " "))
        case .askedForReview(let people, let teams):
            if people == [event.actor], teams == 0 { return (Icons.eventReview, "took on the review") }
            return (Icons.eventReview, "asked \(details.names(of: people, teams: teams)) for " + (people.count + teams > 1 ? "reviews" : "a review"))
        case .tookBackRequest(let people, let teams):
            return (Icons.eventReview, "took back the request to \(details.names(of: people, teams: teams)) for a review")
        case .reopened: return (Icons.eventDot, "reopened this")
        case .markedReady: return (Icons.eventReview, "marked this as ready for review")
        case .madeDraft: return (Icons.eventEdit, "turned this back into a draft")
        case .renamed(let from, let to): return (Icons.eventEdit, "renamed this from “\(from)” to “\(to)”")
        case .changedBase(let from, let to): return (Icons.branch(1.4), "changed the branch it goes into from \(from) to \(to)")
        case .deletedBranch: return (Icons.branch(1.4), "deleted the branch \(details.pull.headBranch)")
        case .restoredBranch: return (Icons.branch(1.4), "restored the branch \(details.pull.headBranch)")
        case .comment, .review, .commits, .merged, .closed, .dismissedReview: return (Icons.eventDot, "")
        }
    }

    // MARK: What's new

    private var newLine: some View {
        HStack(spacing: z(10)) {
            K.accent.frame(width: z(40), height: 1)
            Text(Formatters.count(page.newCount, "new comment", "new comments") + " since you last looked")
                .font(.system(size: z(11), weight: .bold))
                .foregroundStyle(K.accent)
                .fixedSize()
            K.accent.frame(height: 1)
        }
        .padding(.bottom, z(14))
        .background(K.content)
        .onScrollVisibilityChange(threshold: 0.6) { if $0 { page.hasSeenNew = true } }
    }

}

/// The conversations a review began: the first ones, when it's a long list, and more with a click.
private struct ReviewThreads: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let threads: [ReviewThread]
    let now: Date
    @State private var limit = ReviewThreads.first

    static let first = 12

    var body: some View {
        // (A few more aren't worth a click.)
        let count = threads.count < limit + 4 ? threads.count : limit
        ForEach(threads.prefix(count)) { PullRequestThreadView(repository: repository, page: page, thread: $0, now: now) }
        if count < threads.count {
            Button { limit += 2 * Self.first } label: {
                Text("Show \(min(threads.count - count, 2 * Self.first)) More of \(threads.count) Conversations")
                    .font(.system(size: z(12), weight: .semibold))
                    .foregroundStyle(K.accentText)
                    .padding(.horizontal, z(8))
                    .frame(height: z(26))
                    .contentShape(Rectangle())
            }
            .buttonStyle(AccentPlateStyle())
            .padding(.leading, -z(8))
        }
    }
}

/// Where a long conversation leaves its middle out: how much, and the way to it.
private struct MoreLines: View {
    let count: Int
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            HStack(spacing: z(7)) {
                Text("\(count.formatted()) not shown").font(.system(size: z(12))).foregroundStyle(K.label2)
                Text("Show More").font(.system(size: z(12), weight: .semibold)).foregroundStyle(K.accentText)
            }
            .frame(maxWidth: .infinity)
            .frame(height: z(34))
            .contentShape(Rectangle())
        }
        .buttonStyle(AccentPlateStyle())
        .background(K.content)
        .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, style: StrokeStyle(lineWidth: 1, dash: [z(3), z(3)])))
        .padding(.leading, z(42))
        .padding(.bottom, z(16))
        .help("Shows the next ones. All of them are on GitHub, too.")
    }
}

extension ScrollViewProxy {
    /// Scrolls to something in a lazy list that may be far from what shows. The rows between have only guessed heights until
    /// they were there once, so it takes a few steps, each nearer. `isWanted`: nothing else was asked for meanwhile.
    func bring(_ id: String, to anchor: UnitPoint, while isWanted: () -> Bool) async {
        for wait in [0, 40, 120, 260] {
            try? await Task.sleep(for: .milliseconds(wait))
            guard isWanted() else { return }
            scrollTo(id, anchor: anchor)
        }
    }
}

/// How the checks went, as a line of the conversation.
struct ChecksLine {
    let icon: EventIcon
    let text: String

    init(_ checks: [HostingCheck]) {
        let failed = checks.filter { $0.outcome == .failed }, open = checks.count { $0.outcome == .running || $0.outcome == .waiting }
        if !failed.isEmpty {
            icon = .tinted(Icons.eventClose, K.err)
            let names = failed.prefix(3).map(\.name).joined(separator: ", ") + (failed.count > 3 ? " and \(failed.count - 3) more" : "")
            text = Formatters.count(failed.count, "failing check", "failing checks") + ": " + names
        } else if open > 0 {
            icon = .tinted(Icons.eventDot, K.warn)
            text = "Checks are running: \(checks.count - open) of \(checks.count) done"
        } else {
            icon = .tinted(Icons.eventCheck, K.ok)
            text = checks.count == 1 ? "The check passed" : "All \(checks.count) checks passed"
        }
    }
}

/// `.tic`: the round icon of a line in the conversation.
enum EventIcon {
    case plain(SVGIcon)
    /// White on its color: a decision.
    case filled(SVGIcon, Color)
    case tinted(SVGIcon, Color)
}

/// `.dtli.ev`: an icon on the line, a sentence about who did what when, and what goes with it.
private struct EventLine<What: View, Below: View>: View {
    let icon: EventIcon
    var avatar: HostingPerson?
    var who: String?
    let date: Date
    let now: Date
    /// The space between the sentence and what's below it.
    var gap: CGFloat = 8
    @ViewBuilder var what: What
    @ViewBuilder var below: Below

    var body: some View {
        HStack(alignment: .top, spacing: z(10)) {
            mark
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: z(6)) {
                    if let avatar {
                        PersonAvatar(person: avatar).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + z(4.5) }
                    }
                    sentence
                }
                .frame(minHeight: z(24))
                VStack(alignment: .leading, spacing: z(8)) { below }
                    .padding(.top, Below.self == EmptyView.self ? 0 : z(gap))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, z(42))
    }

    private var sentence: some View {
        // One text, so a long one breaks where a line ends.
        let name = who.map { Text($0 + " ").font(KFont.weighted(12.5, 0.35)).foregroundStyle(K.label) } ?? Text("")
        return Text("\(name)\(what as? Text ?? Text("")) \(Text("· " + Formatters.shortRelative(date, now: now)))")
            .font(.system(size: z(12.5)))
            .lineSpacing(z(4))
            .foregroundStyle(K.label2)
            .fixedSize(horizontal: false, vertical: true)
            .help(date.formatted(date: .complete, time: .shortened))
    }

    @ViewBuilder
    private var mark: some View {
        let side = z(24)
        switch icon {
        case .plain(let icon): ring(icon, K.label2)
        case .tinted(let icon, let color): ring(icon, color)
        case .filled(let icon, let color):
            Icon(icon, size: 14).foregroundStyle(.white).frame(width: side, height: side).background(Circle().fill(color))
        }
    }

    private func ring(_ icon: SVGIcon, _ color: Color) -> some View {
        Icon(icon, size: 14)
            .foregroundStyle(color)
            .frame(width: z(24), height: z(24))
            .background(Circle().fill(K.content))
            .overlay(Circle().strokeBorder(K.sepStrong, lineWidth: 1))
    }
}

extension EventLine where Below == EmptyView {
    init(icon: EventIcon, avatar: HostingPerson? = nil, who: String? = nil, date: Date, now: Date, @ViewBuilder what: () -> What) {
        self.init(icon: icon, avatar: avatar, who: who, date: date, now: now, what: what, below: { EmptyView() })
    }
}

/// The commits someone added, by their first lines.
private struct CommitLines: View {
    let commits: [HostingCommit]
    let show: (String) -> Void
    @State private var showsAll = false
    private static let first = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(showsAll || commits.count <= Self.first + 1 ? commits : Array(commits.prefix(Self.first))) { commit in
                Button { show(commit.id) } label: {
                    HStack(spacing: z(8)) {
                        Text(commit.id.prefix(7)).font(KFont.hash).foregroundStyle(K.label2)
                        Text(commit.summary).font(.system(size: z(12.5))).lineLimit(1).truncationMode(.tail)
                    }
                    .padding(.horizontal, z(6))
                    .frame(height: z(22))
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverPlateStyle(radius: z(5)))
                .padding(.horizontal, -z(6))
                .help(commit.summary + "\nShow only this commit’s changes")
            }
            if !showsAll, commits.count > Self.first + 1 {
                Button { showsAll = true } label: {
                    Text("Show \(commits.count - Self.first) More").font(.system(size: z(12), weight: .semibold)).foregroundStyle(K.accentText)
                        .frame(height: z(22))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// `.tcard`: a comment, or the description, by someone.
private struct CommentCard: View {
    let page: OpenPullRequest
    let comment: HostingComment
    let details: PullRequestDetails
    let now: Date
    var isDescription = false

    private var place: HostingCommentPlace { isDescription ? .description : .conversation }

    var body: some View {
        HStack(alignment: .top, spacing: z(12)) {
            PersonAvatar(person: comment.author, size: 28).padding(.top, z(3))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: z(6)) {
                    Text(comment.author.displayName).font(KFont.weighted(12.5, 0.35)).lineLimit(1)
                    WhenText(date: comment.created, now: now, before: isDescription ? "opened " : "")
                    if comment.edited != nil { Text("· edited").font(.system(size: z(11.5))).foregroundStyle(K.label2) }
                    Spacer(minLength: 0)
                    if comment.author.login == details.viewer.login {
                        WordChip(text: "You")
                    } else if comment.author.login == details.pull.author.login {
                        WordChip(text: "Author")
                    }
                    CommentMenu(page: page, comment: comment, place: place).padding(.leading, -z(4))
                }
                .font(.system(size: z(12.5)))
                .padding(.leading, z(12))
                .padding(.trailing, z(10))
                .frame(height: z(34))
                .background(K.alt)
                .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
                VStack(alignment: .leading, spacing: z(10)) {
                    if let written = page.edits[comment.id] {
                        EditBox(page: page, comment: comment, place: place, written: written)
                    } else {
                        HostingCommentBody(page: page, comment: comment, none: isDescription ? "No description." : nil)
                    }
                    if !comment.reactions.isEmpty { ReactionPills(page: page, comment: comment) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: z(10), leading: z(12), bottom: z(12), trailing: z(12)))
            }
            .background(K.content)
            .clipShape(RoundedRectangle(cornerRadius: z(8), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 1))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isDescription ? "Description" : "Comment by \(comment.author.displayName)")
    }
}

/// `.tcard.tsm`: the words of a review.
private struct ReviewWords: View {
    let page: OpenPullRequest
    let comment: HostingComment

    var body: some View {
        VStack(alignment: .leading, spacing: z(10)) {
            if let written = page.edits[comment.id] {
                EditBox(page: page, comment: comment, place: .review, written: written)
            } else {
                HStack(alignment: .top, spacing: z(8)) {
                    HostingCommentBody(page: page, comment: comment).frame(maxWidth: .infinity, alignment: .leading)
                    CommentMenu(page: page, comment: comment, place: .review).padding(.trailing, -z(4))
                }
            }
            if !comment.reactions.isEmpty { ReactionPills(page: page, comment: comment) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, z(12))
        .padding(.vertical, z(9))
        .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.content))
        .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 1))
    }
}
