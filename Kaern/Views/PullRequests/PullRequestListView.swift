import KaernKit
import SwiftUI

/// The repository's pull requests, as wide as the center and the right panel together: a row for each, with how its checks
/// and reviews went, and the same All · Mine · Review as in the sidebar. A click opens one.
struct PullRequestListView: View {
    let repository: RepositoryModel
    @State private var room = PullRequestListRoom.wide
    /// The row the arrow keys are on.
    @State private var picked: Int?
    @FocusState private var listFocused: Bool
    @FocusState private var filterFocused: Bool

    private var pulls: PullRequestsModel { repository.pullRequests }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let source = pulls.source {
                switch pulls.stage {
                case .signedOut, .refused:
                    if let notice = PullRequestNotice(pulls: pulls, source: source) { PullRequestNoticePage(notice: notice) }
                case .waiting, .ready:
                    if let notice = PullRequestNotice(pulls: pulls, source: source) {
                        PullRequestNoticeBand(notice: notice, readAt: pulls.readAt)
                    }
                    filterBar
                    rows
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(K.content)
        .onGeometryChange(for: PullRequestListRoom.self) { PullRequestListRoom(width: $0.size.width / UIScale.value) } action: { room = $0 }
        .onChange(of: pulls.filterFocusRequest) { filterFocused = true }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: z(8)) {
            Button { repository.screen = nil } label: {
                HStack(spacing: z(3)) {
                    Icon(Icons.arrowLeft, size: 12)
                    Text("Graph").font(.system(size: z(13), weight: .semibold))
                }
                .foregroundStyle(K.accentText)
                .padding(.leading, z(5))
                .padding(.trailing, z(10))
                .frame(height: z(28))
                .contentShape(Rectangle())
            }
            .buttonStyle(AccentPlateStyle())
            .background { escape }
            HStack(spacing: z(7)) {
                Icon(Icons.pullRequest(1.4), size: 14).foregroundStyle(K.label2)
                Text("Pull Requests").font(KFont.body650).lineLimit(1).fixedSize()
            }
            sourceName
                .layoutPriority(-1)
            Spacer(minLength: 0)
            if pulls.isSignedIn, room == .wide {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(updated(now: context.date))
                        .font(.system(size: z(11.5)))
                        .foregroundStyle(K.label2)
                        .lineLimit(1)
                }
            }
            if pulls.isSignedIn {
                GhostButton(title: "Refresh") { pulls.refresh() }
                    .disabled(pulls.isReading)
            }
            GhostButton(title: "Open on GitHub") { pulls.openPage(pulls.source?.pullRequestsPage) }
        }
        .padding(.leading, z(8))
        .padding(.trailing, z(12))
        .frame(height: z(44))
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
    }

    /// Esc: out of the filter field first, with what's typed in it, then back to the graph.
    private var escape: some View {
        Button("") {
            if filterFocused || !pulls.query.isEmpty {
                pulls.query = ""
                listFocused = true
            } else {
                repository.screen = nil
            }
        }
        .keyboardShortcut(.cancelAction)
        .buttonStyle(.plain)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Whose pull requests these are. With more than one GitHub repository among the remotes (a fork, and the one it was
    /// made from) a menu to change it.
    @ViewBuilder
    private var sourceName: some View {
        if let source = pulls.source {
            // (As GitHub writes it, unless its server has to be named, too.)
            let title = pulls.title(of: source), name = Text(title == source.fullName ? pulls.list?.repository ?? title : title).font(.system(size: z(12)))
            if pulls.sources.count > 1 {
                Menu {
                    ForEach(pulls.sources, id: \.self) { other in
                        Button { pulls.choose(other) } label: {
                            if other == source { Label(title, systemImage: "checkmark") } else { Text(pulls.title(of: other)) }
                        }
                    }
                } label: {
                    HStack(spacing: z(4)) {
                        name.lineLimit(1)
                        Icon(Icons.chevronDown, size: 9)
                    }
                    .foregroundStyle(K.label2)
                    .padding(.horizontal, z(6))
                    .frame(height: z(24))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(HoverPlateStyle(radius: z(6)))
                .menuIndicator(.hidden)
                .help("Your remotes are on more than one GitHub repository: choose whose pull requests show")
            } else {
                name.foregroundStyle(K.label2).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private func updated(now: Date) -> String {
        if pulls.isReading { return "Updating…" }
        guard let readAt = pulls.readAt else { return "" }
        return "Updated " + Formatters.shortRelative(readAt, now: now)
    }

    // MARK: Filters

    private var filterBar: some View {
        @Bindable var pulls = pulls
        return HStack(spacing: z(8)) {
            PullRequestSegments(pulls: pulls, isClosed: pulls.showsClosed)
            CountSegments(choices: [
                .init(value: false, title: "Open", count: pulls.count(.all)),
                .init(value: true, title: "Closed", count: pulls.count(.all, closed: true), help: "Merged, or closed without merging"),
            ], selection: $pulls.showsClosed, label: "Open or closed")
            Spacer(minLength: 0)
            HStack(spacing: z(6)) {
                Icon(Icons.search(1.4), size: 13).foregroundStyle(K.label2)
                TextField("Filter by #, title, author or branch", text: $pulls.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: z(12)))
                    .foregroundStyle(K.label)
                    .focused($filterFocused)
                    .onSubmit { listFocused = true }
                if !pulls.query.isEmpty {
                    Button { pulls.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(K.label3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filter")
                }
            }
            .padding(.horizontal, z(9))
            .frame(width: z(room == .tight ? 150 : 250), height: z(26))
            .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.hover))
        }
        .padding(.leading, z(16))
        .padding(.trailing, z(12))
        .frame(height: z(42))
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
        .disabled(pulls.list == nil)
    }

    private var columns: some View {
        HStack(spacing: z(12)) {
            Text("Pull Request").padding(.leading, z(24)).frame(maxWidth: .infinity, alignment: .leading)
            Text("Checks").frame(width: PullRequestListRoom.checks, alignment: .leading)
            if room == .wide { Text("Reviewers").frame(width: PullRequestListRoom.reviewers, alignment: .leading) }
            if room != .tight { Text("Review").frame(width: PullRequestListRoom.review, alignment: .leading) }
            Group {
                if hasMore {
                    // Only the last updated are here: turning them round wouldn't bring the oldest.
                    Text("Updated")
                } else {
                    Button { pulls.oldestFirst.toggle() } label: {
                        HStack(spacing: z(3)) {
                            Text("Updated")
                            Icon(Icons.chevronDown, size: 9).rotationEffect(.degrees(pulls.oldestFirst ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(pulls.oldestFirst ? "Oldest update first · click for newest" : "Newest update first · click for oldest")
                }
            }
            .frame(width: PullRequestListRoom.updated, alignment: .leading)
        }
        .font(.system(size: z(11), weight: .semibold))
        .foregroundStyle(K.label2)
        .lineLimit(1)
        .padding(.horizontal, z(16))
        .frame(height: z(28))
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
    }

    // MARK: Rows

    /// The page that's shown, for its total and what comes after it.
    private var page: PullRequestPage? { pulls.showsClosed ? pulls.closed : pulls.list?.open }
    /// More are on GitHub than are here, and come with Load More. (Yours and the ones waiting on you are searched for. When they're
    /// more than that reads, the list says so.)
    private var hasMore: Bool { page?.next != nil && (pulls.showsClosed || pulls.filter == .all) }

    @ViewBuilder
    private var rows: some View {
        if let list = pulls.list, !pulls.showsClosed, list.open.total == 0 {
            scrolling(pulls.recentlyClosed) { shown, now in
                PullRequestsEmpty(repository: repository, list: list)
                if list.closedTotal > 0 {
                    Text("Recently closed")
                        .font(KFont.weighted(11.5, 0.35))
                        .foregroundStyle(K.label2)
                        .padding(.horizontal, z(16))
                        .frame(maxWidth: .infinity, minHeight: z(32), alignment: .leading)
                        .background(K.alt)
                        .overlay(alignment: .top) { K.sep.frame(height: 1) }
                        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
                    if pulls.closed == nil { closedMissing }
                    lines(shown, now: now)
                }
            }
        } else if page != nil {
            columns
            scrolling(pulls.rows) { shown, now in
                lines(shown, now: now)
                if shown.isEmpty { none }
                foot(shown.count)
            }
        } else {
            columns
            if pulls.showsClosed { closedMissing } else { PullRequestSkeleton() }
            Spacer(minLength: 0)
        }
    }

    /// In the place of the closed ones: they're on their way, or they couldn't be read. (The band over the list says why.)
    @ViewBuilder
    private var closedMissing: some View {
        if pulls.problem == nil || pulls.isReading || pulls.isReadingMore {
            PullRequestSkeleton()
        } else {
            Text("The closed pull requests aren’t on your Mac yet")
                .font(.system(size: z(13)))
                .foregroundStyle(K.label2)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, z(16))
                .padding(.vertical, z(48))
        }
    }

    /// The rows in a list ↑ and ↓ walk through, and Return opens one of. `content` gets the time as well, every minute, for
    /// how long ago things were.
    private func scrolling(_ shown: [PullRequest], @ViewBuilder content: @escaping ([PullRequest], Date) -> some View) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                TimelineView(.everyMinute) { _ in
                    LazyVStack(alignment: .leading, spacing: 0) { content(shown, .now) }
                }
            }
            .contextClip()
            // The arrow keys work as soon as the list is there. (In the next turn: the view isn't one that can have the
            // keyboard yet.)
            .onAppear { Task { if !filterFocused { listFocused = true } } }
            .arrowKeySteps($listFocused) { step in
                guard !shown.isEmpty else { return .ignored }
                let next = shown[ArrowKeyStep.target(from: shown.firstIndex { $0.number == picked }, by: step, count: shown.count)].number
                picked = next
                proxy.scrollTo(next)
                return .handled
            }
            .onKeyPress(.return) {
                guard let pull = shown.first(where: { $0.number == picked }) else { return .ignored }
                pulls.open(pull)
                return .handled
            }
        }
    }

    private func lines(_ shown: [PullRequest], now: Date) -> some View {
        let current = pulls.current?.number
        return ForEach(shown) { pull in
            PullRequestRow(pull: pull, now: now, room: room, isCurrent: pull.number == current, isPicked: pull.number == picked,
                           viewer: pulls.list?.viewer.login ?? "")
                .onTapGesture {
                    picked = pull.number
                    listFocused = true
                    pulls.open(pull)
                }
                .contextTarget(.pullRequest(pull.number), ring: ContextRing(radius: 0, inset: 1))
                .id(pull.number)
        }
    }

    private var none: some View {
        let query = pulls.query.trimmingCharacters(in: .whitespaces)
        let kind = pulls.showsClosed ? "closed" : "open"
        return VStack(spacing: z(10)) {
            Text(page?.total == 0 ? "No \(kind) pull requests"
                : !query.isEmpty ? "No pull requests match “\(query)”"
                : pulls.filter == .mine ? "None of the \(kind) ones are yours" : "Nothing is waiting on your review")
                .font(.system(size: z(13)))
                .foregroundStyle(K.label2)
            if !query.isEmpty { GhostButton(title: "Clear Filter") { pulls.query = "" } }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, z(16))
        .padding(.vertical, z(48))
    }

    private func foot(_ shown: Int) -> some View {
        let total = page?.total ?? 0
        let kind = (pulls.showsClosed ? "closed" : "open") + (total == 1 ? " pull request" : " pull requests")
        let found = pulls.showsClosed ? nil : pulls.foundTotal(pulls.filter)
        return HStack(spacing: z(10)) {
            Text(found.map { "Showing \(shown.formatted()) of \($0.formatted()) that \(pulls.filter == .mine ? "are yours" : "wait on your review")" }
                ?? (shown == total ? "\(total.formatted()) \(kind)" : "Showing \(shown.formatted()) of \(total.formatted()) \(kind)"))
                .font(.system(size: z(11.5)))
                .foregroundStyle(K.label3)
            if found != nil {
                GhostButton(title: "Show All on GitHub") { pulls.openPage(pulls.filter == .mine ? pulls.source?.yoursPage : pulls.source?.waitingPage) }
            } else if hasMore {
                GhostButton(title: pulls.isReadingMore ? "Loading…" : "Load More") { pulls.readMore() }
                    .disabled(pulls.isReadingMore)
            }
        }
        .padding(EdgeInsets(top: z(10), leading: z(16), bottom: z(14), trailing: z(16)))
    }
}

/// How much of a row fits: a narrow list drops the reviewers' faces, then the review.
nonisolated enum PullRequestListRoom {
    case wide, narrow, tight

    init(width: CGFloat) {
        self = width < 620 ? .tight : width < 780 ? .narrow : .wide
    }

    static var checks: CGFloat { z(104) }
    static var reviewers: CGFloat { z(64) }
    static var review: CGFloat { z(140) }
    static var updated: CGFloat { z(92) }
}

/// `.wrow`: where it stands, its title over its number, author and branches, then checks, reviewers, review and the last update.
private struct PullRequestRow: View {
    let pull: PullRequest
    let now: Date
    let room: PullRequestListRoom
    let isCurrent: Bool
    let isPicked: Bool
    let viewer: String
    @State private var hovering = false

    var body: some View {
        HStack(spacing: z(12)) {
            Icon(pull.standing.icon, size: 12)
                .foregroundStyle(pull.standing.color)
                .accessibilityLabel(pull.standing.title)
            VStack(alignment: .leading, spacing: z(4)) {
                HStack(spacing: z(6)) {
                    Text(pull.title).font(.system(size: z(13), weight: .semibold)).lineLimit(1)
                    PullRequestChip(pull)
                    if isCurrent {
                        Icon(Icons.check, size: 13).foregroundStyle(K.accent).help("The branch you’re on").accessibilityLabel("The branch you’re on")
                    }
                }
                HStack(spacing: z(5)) {
                    Text(verbatim: "#\(pull.number) \(pull.timeline(now: now))").layoutPriority(1)
                    Text("·")
                    Text("\(pull.headLabel) → \(pull.baseBranch)").font(.system(size: z(11), design: .monospaced))
                }
                .font(.system(size: z(11.5)))
                .foregroundStyle(K.label2)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PullRequestChecksLabel(checks: pull.checks).frame(width: PullRequestListRoom.checks, alignment: .leading)
            if room == .wide {
                PullRequestReviewers(reviewers: pull.reviewers, viewer: viewer).frame(width: PullRequestListRoom.reviewers, alignment: .leading)
            }
            if room != .tight { PullRequestReviewLabel(review: pull.review).frame(width: PullRequestListRoom.review, alignment: .leading) }
            Text(Formatters.updated(pull.isOpen ? pull.updated : pull.ended ?? pull.updated, now: now))
                .font(.system(size: z(11.5)))
                .foregroundStyle(K.label2)
                .lineLimit(1)
                .frame(width: PullRequestListRoom.updated, alignment: .leading)
        }
        .padding(.horizontal, z(16))
        .frame(height: z(54))
        .background(isPicked ? K.accentSoft : hovering ? K.hover : .clear)
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(pull.tooltip)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

/// `.lemp`: nothing is open. With commits the default branch doesn't have, the way to a new one.
private struct PullRequestsEmpty: View {
    let repository: RepositoryModel
    let list: PullRequestList

    var body: some View {
        let pulls = repository.pullRequests
        let unmerged = pulls.unmerged.flatMap { $0.count > 0 ? $0 : nil }
        VStack(spacing: z(6)) {
            Text(list.closedTotal > 0 ? "No open pull requests" : "No pull requests yet")
                .font(.system(size: z(16), weight: .bold))
            Text(unmerged.map { "\($0.branch) has \(Formatters.count($0.count, "commit that isn’t", "commits that aren’t")) in \($0.base)." }
                ?? "When someone opens one on \(list.repository), it shows up here and in the sidebar.")
                .font(.system(size: z(13)))
                .lineSpacing(z(1))
                .foregroundStyle(K.label2)
                .frame(maxWidth: z(460))
            if let unmerged {
                Group {
                    if let page = createPage(unmerged.branch) {
                        SheetActionButton(title: "Create Pull Request…", primary: true) { pulls.openPage(page) }
                    } else {
                        // GitHub has to have the branch first.
                        SheetActionButton(title: "Publish Branch…", primary: true) { repository.from("Pull requests") { repository.push() } }
                            .disabled(repository.activity != nil)
                    }
                }
                .padding(.top, z(10))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(EdgeInsets(top: z(46), leading: z(24), bottom: z(40), trailing: z(24)))
    }

    private func createPage(_ branch: String) -> URL? {
        guard let upstream = repository.refs.localBranch(named: branch)?.upstream,
              let tracked = repository.refs.remoteBranch(named: upstream) else { return nil }
        return repository.remoteURL?.pullRequestPage(branch: tracked.branchName)
    }
}

/// `.lsk`: the first list is on its way.
private struct PullRequestSkeleton: View {
    private static let widths: [(CGFloat, CGFloat)] = [(0.34, 0.46), (0.41, 0.38), (0.27, 0.44), (0.36, 0.40)]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.widths.indices, id: \.self) { index in
                HStack(spacing: z(12)) {
                    Circle().frame(width: z(12), height: z(12))
                    GeometryReader { room in
                        VStack(alignment: .leading, spacing: z(7)) {
                            RoundedRectangle(cornerRadius: z(4)).frame(width: room.size.width * Self.widths[index].0, height: z(10))
                            RoundedRectangle(cornerRadius: z(4)).frame(width: room.size.width * Self.widths[index].1, height: z(10))
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
                .foregroundStyle(K.hover)
                .padding(.horizontal, z(16))
                .frame(height: z(54))
                .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading pull requests")
    }
}

/// `.gate`: the notice in the list's place, or a pull request's.
struct PullRequestNoticePage: View {
    let notice: PullRequestNotice

    var body: some View {
        VStack(spacing: z(7)) {
            Group {
                if notice.kind == .waiting {
                    Spinner(size: 28, lineWidth: z(2.5))
                } else {
                    Icon(notice.icon(0.95), size: 32).foregroundStyle(K.label2)
                }
            }
                .frame(width: z(64), height: z(64))
                .background(RoundedRectangle(cornerRadius: z(18), style: .continuous).fill(K.chip2))
            Text(notice.title)
                .font(.system(size: z(17), weight: .bold))
                .padding(.top, z(10))
            Text(notice.text)
                .font(.system(size: z(13)))
                .lineSpacing(z(2))
                .foregroundStyle(K.label2)
                .frame(maxWidth: z(430))
            if !notice.actions.isEmpty {
                HStack(spacing: z(8)) {
                    ForEach(notice.actions) { SheetActionButton(title: $0.title, primary: $0.isMain, action: $0.run) }
                }
                .padding(.top, z(12))
            }
            if let failure = notice.failure {
                Text(failure)
                    .font(.system(size: z(12.5)))
                    .lineSpacing(z(1.5))
                    .foregroundStyle(K.err)
                    .frame(maxWidth: z(400))
                    .padding(.top, z(12))
            }
            if let note = notice.note {
                Text(note)
                    .font(.system(size: z(11.5)))
                    .lineSpacing(z(1.5))
                    .foregroundStyle(K.label2)
                    .frame(maxWidth: z(400))
                    .padding(.top, z(14))
            }
        }
        .multilineTextAlignment(.center)
        .padding(EdgeInsets(top: z(40), leading: z(40), bottom: z(90), trailing: z(40)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}
