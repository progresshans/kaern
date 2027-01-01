import KaernKit
import SwiftUI

/// The right panel of a pull request's page: what it is, its files, and what to do about it. The same beside the
/// conversation and the changes.
struct PullRequestPanel: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    /// A click on a file: a panel over the center gets out of the way of the code. (The keys leave it: they go from file to
    /// file.)
    var pickedFile: () -> Void = {}
    /// The file list has the keyboard: ↑ ↓ go to the file above or below.
    @FocusState private var filesFocused: Bool
    @FocusState private var filterFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let pull = page.pull {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            about(pull)
                                .padding(.horizontal, z(14))
                                .id("top")
                            Section {
                                files
                            } header: {
                                filesHeader
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contextClip()
                    .arrowKeySteps($filesFocused) { page.step($0) == nil ? .ignored : .handled }
                    // Picked, or scrolled along in the changes: its row stays in sight.
                    .onChange(of: page.side == .changes ? page.currentFile : nil) { _, path in if let path { proxy.scrollTo(path) } }
                    // Another one starts at its title. (The list stays the same view, so it keeps the keyboard.)
                    .onChange(of: "\(page.number) \(page.visit)") { proxy.scrollTo("top", anchor: .top) }
                }
                PullRequestBottomBar(repository: repository, page: page, pull: pull)
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(K.inspector)
        .overlay(alignment: .leading) { K.sep.frame(width: 1) }
    }

    // MARK: What it is

    private func about(_ pull: PullRequest) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pull.title)
                .font(KFont.weighted(15, 0.35))
                .lineSpacing(z(2))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, z(14))
            HStack(spacing: z(6)) {
                WordChip(text: pull.state == .merged ? "Merged" : pull.state == .closed ? "Closed" : pull.isDraft ? "Draft" : "Open",
                         look: pull.state == .merged ? .merged : pull.state == .closed ? .closed : pull.isDraft ? .draft : .open)
                Text(verbatim: "#\(pull.number)").font(KFont.hash)
                Text("· " + pull.authorTitle).lineLimit(1).truncationMode(.tail)
            }
            .font(.system(size: z(11.5)))
            .foregroundStyle(K.label2)
            .padding(.top, z(7))
            VStack(alignment: .leading, spacing: 0) {
                field("From") { BranchChip(name: pull.headLabel, isHead: true) }
                field("Into") { BranchChip(name: pull.baseBranch) }
                field("Reviewers") { PullRequestReviewerList(repository: repository, page: page, pull: pull) }
                field("Checks") { PullRequestCheckList(repository: repository, page: page, pull: pull) }
                if let labels = page.details?.labels, !labels.isEmpty {
                    field("Labels") {
                        FlowLayout(spacing: z(5)) { ForEach(labels) { LabelChip(label: $0) } }
                            .padding(.vertical, z(2.5))
                    }
                }
            }
            .padding(.top, z(11))
        }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: z(8)) {
            Text(title)
                .font(.system(size: z(12)))
                .foregroundStyle(K.label2)
                .frame(width: z(70), height: z(25), alignment: .leading)
            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, minHeight: z(25), alignment: .leading)
        }
        .font(.system(size: z(12.5)))
    }

    // MARK: Files

    private var filesHeader: some View {
        @Bindable var page = page
        let count = page.files.isEmpty ? page.details?.fileCount : page.files.count
        let viewed = page.viewedCount
        return VStack(alignment: .leading, spacing: z(8)) {
            HStack(spacing: z(6)) {
                Text(count.map { Formatters.count($0, "file changed", "files changed") } ?? "Files")
                LineCounts(additions: page.commit == nil ? page.details?.additions : page.files.reduce(0) { $0 + $1.additions },
                           deletions: page.commit == nil ? page.details?.deletions : page.files.reduce(0) { $0 + $1.deletions })
                Spacer(minLength: 0)
                if viewed > 0, page.commit == nil {
                    Text(viewed < page.files.count ? "\(viewed) of \(page.files.count) viewed" : viewed == 1 ? "Viewed" : "All viewed")
                }
            }
            .lineLimit(1)
            .frame(height: z(18))
            if page.hasManyFiles {
                HStack(spacing: z(6)) {
                    HStack(spacing: z(6)) {
                        Icon(Icons.search(1.4), size: 13).foregroundStyle(K.label2)
                        TextField("Filter files", text: $page.fileQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: z(12)))
                            .foregroundStyle(K.label)
                            .focused($filterFocused)
                            .onSubmit { enterList() }
                            .onKeyPress(.downArrow) {
                                enterList()
                                return .handled
                            }
                            .onKeyPress(.escape) {
                                page.fileQuery = ""
                                return .handled
                            }
                        if !page.fileQuery.isEmpty {
                            Button { page.fileQuery = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(K.label3) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear filter")
                        }
                    }
                    .padding(.horizontal, z(9))
                    .frame(height: z(24))
                    .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.hover))
                    if viewed > 0 || page.hidesViewed {
                        ToggleButton(title: "Hide Viewed", isOn: page.hidesViewed) { page.hidesViewed.toggle() }
                            .help(page.hidesViewed ? "Show the viewed files again" : "Show only the files you haven’t viewed")
                    }
                }
                .fontWeight(.regular)
            }
        }
        .font(.system(size: z(11.5), weight: .semibold))
        .foregroundStyle(K.label2)
        .padding(EdgeInsets(top: z(9), leading: z(14), bottom: z(8), trailing: z(14)))
        .background(K.inspector)
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
        .padding(.top, z(12))
    }

    /// Return or ↓ in the filter: the first file it shows, and the list has the keyboard.
    private func enterList() {
        guard let first = page.fileRows.rows.lazy.compactMap({ if case .file(let file) = $0 { file.path } else { nil } }).first else { return }
        page.show(file: first)
        filesFocused = true
    }

    @ViewBuilder
    private var files: some View {
        let (rows, hidden) = page.fileRows
        let current = page.side == .changes ? page.currentFile : nil
        let edges = EdgeInsets(top: 0, leading: z(14), bottom: 0, trailing: z(14))
        Color.clear.frame(height: z(5))
        ForEach(rows) { row in
            Group {
                switch row {
                case .folder(let folder):
                    PullRequestFolderRow(folder: folder, root: repository.name) {
                        if folder.isFolded { page.foldedFolders.remove(folder.path) } else { page.foldedFolders.insert(folder.path) }
                    }
                    .contextTarget(.pullRequestFolder(path: folder.path, number: page.number), ring: ContextRing(radius: z(6), inset: 0))
                    .padding(.top, row.id == rows.first?.id ? 0 : z(3))
                case .file(let file):
                    PullRequestFileRow(file: file, isCurrent: file.path == current, isInFolder: page.hasManyFiles) {
                        filesFocused = true
                        page.show(file: file.path)
                        pickedFile()
                    }
                    .contextTarget(.pullRequestFile(path: file.path, number: page.number), ring: ContextRing(radius: z(6), inset: 0))
                    .padding(.leading, page.hasManyFiles ? z(14) : 0)
                }
            }
            .padding(edges)
        }
        Group {
            if page.details == nil {
                Text(page.problem == nil ? "Loading the files…" : "The files load with the rest.")
                    .padding(.top, z(6))
            } else if rows.isEmpty, hidden == 0 {
                let query = page.fileQuery.trimmingCharacters(in: .whitespaces)
                Text(query.isEmpty ? "No files" : "No files match “\(query)”")
                    .padding(EdgeInsets(top: z(8), leading: z(10), bottom: z(8), trailing: z(10)))
            } else if hidden > 0 {
                Button { page.hidesViewed = false } label: {
                    Text("Show " + Formatters.count(hidden, "viewed file", "viewed files"))
                        .font(.system(size: z(11.5), weight: .semibold))
                        .foregroundStyle(K.accentText)
                        .padding(.horizontal, z(6))
                        .frame(height: z(26))
                        .contentShape(Rectangle())
                }
                .buttonStyle(AccentPlateStyle())
                .padding(.leading, z(4))
            }
        }
        .font(.system(size: z(12)))
        .foregroundStyle(K.label2)
        .padding(edges)
        Color.clear.frame(height: z(10))
    }
}

/// `.ghost.tog`: a small button that stays pressed.
private struct ToggleButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: z(11.5), weight: .semibold))
                .foregroundStyle(isOn ? K.accentText : K.label)
                .lineLimit(1)
                .padding(.horizontal, z(9))
                .frame(height: z(24))
                .background {
                    if isOn { RoundedRectangle(cornerRadius: z(7), style: .continuous).fill(K.accentSoft) } else { Color.clear.controlSurface(radius: z(7)) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// `.fdr`: a folder with how many files in it changed; a click folds it.
private struct PullRequestFolderRow: View {
    let folder: OpenPullRequest.Folder
    let root: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let isDone = folder.viewed == folder.count
        Button(action: action) {
            HStack(spacing: z(6)) {
                Icon(Icons.chevronDown, size: 10)
                    .foregroundStyle(K.label2)
                    .rotationEffect(.degrees(folder.isFolded ? -90 : 0))
                    .opacity(isDone ? 0.5 : 1)
                Text(folder.path.isEmpty ? "\(root) (root)" : String(folder.path.dropLast()))
                    .font(.system(size: z(12)))
                    .foregroundStyle(K.label2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .opacity(isDone ? 0.5 : 1)
                Text(folder.count.formatted())
                    .font(.system(size: z(10.5), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(K.label2)
                    .padding(.horizontal, z(5))
                    .frame(minWidth: z(17), minHeight: z(15))
                    .background(Capsule().fill(K.chip2))
                    .opacity(isDone ? 0.6 : 1)
                Spacer(minLength: 0)
            }
            .padding(.leading, z(4))
            .padding(.trailing, z(6))
            .frame(height: KMetric.fileRow)
            .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(hovering ? K.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(folder.path + " · " + Formatters.count(folder.count, "file", "files") + (isDone ? ", all viewed" : folder.viewed > 0 ? ", \(folder.viewed) viewed" : ""))
        .accessibilityValue(folder.isFolded ? "Folded" : "Shown")
    }
}

/// `.file`: a file of the pull request, like a commit's: its kind (a check once you viewed it), its path, the conversations on
/// it, its lines.
private struct PullRequestFileRow: View {
    let file: OpenPullRequest.File
    let isCurrent: Bool
    let isInFolder: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let isDim = file.isViewed && !isCurrent
        Button(action: action) {
            HStack(spacing: z(7)) {
                if file.isViewed {
                    Icon(Icons.check, size: 13)
                        .foregroundStyle(isCurrent ? .white : K.label2)
                        .frame(width: z(16), height: z(16))
                        .accessibilityLabel("Viewed")
                } else {
                    StatusTile(letter: file.letter, selected: isCurrent)
                }
                FilePathText(path: file.path, showsDirectory: !isInFolder, selected: isCurrent)
                    .opacity(isDim ? 0.5 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if file.threads > 0 {
                    HStack(spacing: z(3)) {
                        Icon(Icons.bubble, size: 12)
                        Text((file.unresolved > 0 ? file.unresolved : file.threads).formatted()).font(KFont.weighted(11, 0.35)).monospacedDigit()
                    }
                    .foregroundStyle(isCurrent ? .white : file.unresolved > 0 ? K.mod : K.label2)
                    .help(file.unresolved > 0 ? Formatters.count(file.unresolved, "unresolved conversation", "unresolved conversations") : "All conversations resolved")
                    .accessibilityElement(children: .combine)
                }
                LineCounts(additions: file.additions, deletions: file.deletions, selected: isCurrent)
                    .opacity(isDim ? 0.5 : 1)
            }
            .padding(.horizontal, z(6))
            .frame(height: KMetric.fileRow)
            .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(isCurrent ? K.sel : hovering ? K.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(file.path + (file.changedSinceViewed ? "\nChanged since you viewed it" : ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: - Reviewers and checks

/// Who reviews it, and how each one's review stands.
struct PullRequestReviewerList: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let pull: PullRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(pull.reviewers, id: \.person.login) { reviewer in
                let isYou = reviewer.person.login == page.details?.viewer.login
                Row(mark: StateMark(reviewer.verdict), name: page.details?.title(of: reviewer.person) ?? reviewer.person.displayName, state: Self.state(reviewer.verdict),
                    action: isYou || !page.canAskForReviews || !page.canSend ? nil : reviewer.verdict == .requested
                        ? ("Remove", "Take back the request to \(reviewer.person.displayName)", { page.takeBackRequest(to: reviewer.person) })
                        : ("Ask Again", "Ask \(reviewer.person.displayName) to review it again", { page.askForReview(reviewer.person, again: true) }))
            }
            if pull.asksTeam { Row(mark: StateMark(.asked), name: "A team", state: "review requested") }
            if pull.reviewers.isEmpty, !pull.asksTeam {
                Text(pull.isDraft ? "No one asked yet" : "No reviews yet").foregroundStyle(K.label2).frame(height: z(25))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, page.canAskForReviews ? z(22) : 0)
        .overlay(alignment: .topTrailing) { if page.canAskForReviews { AskButton(page: page).padding(.top, z(2.5)).padding(.trailing, -z(4)) } }
    }

    /// A reviewer and how the review stands; under the pointer what can be done about it.
    private struct Row: View {
        let mark: StateMark
        let name: String
        let state: String
        var action: (title: String, help: String, run: () -> Void)?
        @State private var hovering = false

        var body: some View {
            HStack(spacing: z(7)) {
                mark
                Text(name).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                Spacer(minLength: 0)
                if hovering, let action {
                    Button(action: action.run) {
                        Text(action.title)
                            .font(.system(size: z(11.5), weight: .semibold))
                            .foregroundStyle(K.accentText)
                            .padding(.horizontal, z(6))
                            .frame(height: z(20))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(AccentPlateStyle())
                    .fixedSize()
                    .padding(.trailing, -z(6))
                    .help(action.help)
                } else {
                    Text(state).font(.system(size: z(11.5))).foregroundStyle(K.label2).lineLimit(1)
                }
            }
            .frame(height: z(25))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(state)")
            .accessibilityActions { if let action { Button(action.title, action: action.run) } }
        }
    }

    /// `.rqb`: +, which asks someone for a review.
    private struct AskButton: View {
        let page: OpenPullRequest
        @State private var hovering = false

        var body: some View {
            @Bindable var page = page
            Button { page.isAsking = true } label: {
                Icon(Icons.plus, size: 12)
                    .foregroundStyle(hovering || page.isAsking ? K.label : K.label2)
                    .frame(width: z(20), height: z(20))
                    .background(RoundedRectangle(cornerRadius: z(5), style: .continuous).fill(hovering || page.isAsking ? K.hover : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Request a review")
            .accessibilityLabel("Request a review")
            .popover(isPresented: $page.isAsking, arrowEdge: .bottom) {
                if let details = page.details { AskForReviewPopover(page: page, details: details) }
            }
        }
    }

    static func state(_ verdict: PullRequest.Reviewer.Verdict) -> String {
        switch verdict {
        case .requested: "review requested"
        case .approved: "approved"
        case .changesRequested: "changes requested"
        case .commented: "commented"
        }
    }
}

/// The checks in one line, with the list under it. Failing ones show without a click, and each opens its log.
struct PullRequestCheckList: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let pull: PullRequest
    @State private var isOpen = false
    @State private var isShut = false

    var body: some View {
        if let checks = page.checks, !checks.isEmpty {
            let failing = checks.filter { $0.outcome == .failed }
            let rows = isOpen ? Self.sorted(checks) : isShut ? [] : failing
            Button {
                // The failing ones show by themselves: the first click brings the others, the next puts all away.
                if isOpen { (isOpen, isShut) = (false, true) } else { (isOpen, isShut) = (true, false) }
            } label: {
                HStack(spacing: z(7)) {
                    StateMark(Self.mark(ChecksSummary(checks)))
                    Text(Self.title(checks)).lineLimit(1)
                    Spacer(minLength: 0)
                    Icon(Icons.arrowRight, size: 10).foregroundStyle(K.label2).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, z(6))
                .frame(height: z(25))
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverPlateStyle(radius: z(6)))
            .padding(.horizontal, -z(6))
            .help(isOpen ? "Hide the checks" : "Show the checks")
            .accessibilityValue(isOpen ? "Open" : "Folded")
            ForEach(rows) { check in CheckRow(check: check) { page.pulls?.openPage(check.page) } }
            if !rows.isEmpty, !page.failedRuns.isEmpty {
                Button { page.rerunFailedChecks() } label: {
                    Text(failing.count == 1 ? "Re-run Failed Check" : "Re-run Failed Checks")
                        .font(.system(size: z(11.5), weight: .semibold))
                        .foregroundStyle(K.accentText)
                        .padding(.horizontal, z(6))
                        .frame(height: z(20))
                        .contentShape(Rectangle())
                }
                .buttonStyle(AccentPlateStyle())
                .disabled(!page.canSend || page.sending.contains("rerun"))
                .padding(EdgeInsets(top: z(1), leading: z(31), bottom: z(3), trailing: 0))
            }
        } else if page.details != nil, pull.checkState == .unknown {
            Text("Checks unavailable").foregroundStyle(K.label2).lineLimit(1).frame(height: z(25))
        } else if page.checks != nil || pull.checks?.total == 0 {
            Text("No checks").foregroundStyle(K.label2).frame(height: z(25))
        } else {
            PullRequestChecksLabel(checks: pull.checks).frame(height: z(25))
        }
    }

    static func mark(_ summary: ChecksSummary) -> StateMark.Kind { summary.failed > 0 ? .failed : summary.pending > 0 ? .running : .passed }

    /// "All 4 passed", "Running · 2 of 4 done", "1 failing".
    static func title(_ checks: [HostingCheck]) -> String {
        let summary = ChecksSummary(checks)
        if summary.failed > 0 { return "\(summary.failed) failing" }
        if summary.pending > 0 { return "Running · \(summary.passed) of \(summary.total) done" }
        return summary.total == 0 ? "Skipped" : "All \(summary.total) passed"
    }

    /// What needs a look first.
    static func sorted(_ checks: [HostingCheck]) -> [HostingCheck] {
        let order: [HostingCheck.Outcome] = [.failed, .running, .waiting, .passed, .skipped]
        return order.flatMap { outcome in checks.filter { $0.outcome == outcome } }
    }

    private struct CheckRow: View {
        let check: HostingCheck
        let open: () -> Void

        var body: some View {
            Button(action: open) {
                HStack(spacing: z(7)) {
                    StateMark(check.outcome)
                    Text(check.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(PullRequestCheckList.state(check)).font(.system(size: z(11.5))).foregroundStyle(K.label2).lineLimit(1).fixedSize()
                }
                .padding(.leading, z(22))
                .padding(.trailing, z(6))
                .frame(height: z(25))
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverPlateStyle(radius: z(6)))
            .padding(.horizontal, -z(6))
            .disabled(check.page == nil)
            .help((check.workflow.map { "\($0) · " } ?? "") + check.name + (check.page == nil ? "" : "\nOpen its log on GitHub"))
        }
    }

    /// How long a check took or has been running, or why there's nothing to say about that.
    static func state(_ check: HostingCheck) -> String {
        if let note = check.note { return note }
        switch check.outcome {
        case .waiting: return "queued"
        case .skipped: return "skipped"
        case .running: return check.started.map { "running · " + duration(Date.now.timeIntervalSince($0)) } ?? "running"
        case .passed, .failed:
            guard let started = check.started, let finished = check.finished, finished >= started else { return "" }
            return duration(finished.timeIntervalSince(started))
        }
    }

    /// "42s", "3m 12s", "1h 04m".
    private static func duration(_ seconds: TimeInterval) -> String {
        let seconds = Int(max(0, seconds))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3_600 { return "\(seconds / 60)m " + String(format: "%02ds", seconds % 60) }
        return "\(seconds / 3_600)h " + String(format: "%02dm", seconds / 60 % 60)
    }
}

// MARK: - The bottom

/// Where a pull request stands, in a line, and the one thing that moves it on.
struct PullRequestStand {
    enum Step: Equatable {
        case merge
        case onGitHub
        /// Merge the base branch in here, to resolve what conflicts.
        case mergeBase
        /// That was begun: the files that are left.
        case resolve
    }

    /// Its branch on this Mac.
    struct Local {
        var branch: String?
        var isCheckedOut = false
        /// Commits that aren't pushed yet, while it's checked out.
        var unpushed = 0
        /// Files that still conflict, of a merge that was begun on it.
        var conflicted: [String] = []
        /// Files that would conflict; `nil`: not known.
        var conflicts: [String]?
        var canPush = false
    }

    var mark: StateMark.Kind
    var title: String
    var detail: String
    var step: Step?

    init(_ page: OpenPullRequest, _ pull: PullRequest) {
        let repository = page.pulls?.repository, isCheckedOut = page.isCheckedOut
        let isMerging = isCheckedOut && repository?.operation?.kind == .merge
        self.init(pull, page.details, files: page.files, local: Local(
            branch: page.localBranch, isCheckedOut: isCheckedOut, unpushed: isCheckedOut ? repository?.status.ahead ?? 0 : 0,
            conflicted: isMerging ? repository?.conflictedPaths ?? [] : [], conflicts: page.conflicts, canPush: page.canPushTo))
    }

    /// "SettingsView.swift", "SettingsView.swift and App.swift", "3 files".
    private static func names(_ paths: [String]) -> String {
        let names = paths.map { ($0 as NSString).lastPathComponent }
        return names.count == 1 ? names[0] : names.count == 2 ? names.joined(separator: " and ") : "\(names.count) files"
    }

    init(_ pull: PullRequest, _ details: PullRequestDetails?, files: [OpenPullRequest.File] = [], local: Local = Local()) {
        let base = pull.baseBranch
        mark = .waiting
        detail = switch details?.merging {
        case .unknown: "Checking for conflicts with \(base)…"
        case .conflicts: ""
        case .clean, .blocked, .behind: "No conflicts with \(base)"
        case nil: ""
        }
        switch pull.state {
        case .merged:
            mark = .approved
            title = "Merged into \(base)"
            let commit = details?.mergeCommit.map { "as \($0.prefix(7))" }
            let branch = local.branch != nil && !local.isCheckedOut ? "your local branch can go" : details?.hasHeadBranch == false ? "its branch is gone from GitHub" : nil
            detail = [commit, branch].compactMap(\.self).joined(separator: " · ")
            return
        case .closed:
            mark = .changesRequested
            title = "Closed without merging"
            detail = details.map { $0.hasHeadBranch ? "\(pull.headLabel) is still there" : "Its branch is gone from GitHub" } ?? ""
            return
        case .open: break
        }
        let isApproved = pull.hasRequiredReview
        if !local.conflicted.isEmpty {
            mark = .running
            title = "Merging \(base) on your Mac"
            detail = "Resolve \(Self.names(local.conflicted)), then commit and push"
            step = .resolve
        } else if details?.merging == .conflicts {
            mark = .failed
            title = "Conflicts with \(base)"
            detail = local.conflicts.map { "In " + Self.names($0) } ?? "They have to be resolved before it can go in"
            if local.unpushed > 0 {
                detail = "Push your \(Formatters.count(local.unpushed, "commit", "commits")) if they resolve it"
            } else if local.canPush {
                step = .mergeBase
            }
        } else if pull.isDraft {
            title = "Draft"
            if local.unpushed > 0 {
                detail = local.unpushed == 1 ? "1 commit isn’t pushed yet" : "\(local.unpushed) commits aren’t pushed yet"
            } else if pull.isYours {
                detail = "Mark it as ready to ask for reviews"
            }
        } else if details?.mergesItself == true {
            mark = .running
            title = "Merges by itself"
            detail = "Once its checks and reviews are in"
        } else if pull.review == .changesRequested {
            mark = .changesRequested
            title = "Changes requested"
        } else if case .failing(let failed) = pull.checkState {
            mark = .failed
            title = failed == 1 ? "A check is failing" : "\(failed) checks are failing"
        } else if pull.checkState == .pending {
            mark = .running
            title = "Waiting for the checks"
        } else if pull.waitsOnYou {
            mark = .asked
            title = "Waiting on your review"
            if !files.isEmpty, files.allSatisfy(\.isViewed) {
                detail = files.count == 1 ? "You’ve viewed the only file" : "You’ve viewed all \(files.count) files"
            }
        } else if isApproved, details?.merging == .behind {
            title = "Behind \(base)"
            detail = "\(base) wants its last commits in here first"
            step = .onGitHub
        } else if isApproved, details?.merging == .blocked {
            title = "Not ready to merge"
            detail = "\(base) has rules this doesn’t meet yet"
            step = .onGitHub
        } else if isApproved, pull.checkState == .unknown {
            // An unreadable rollup is not a running check. Keep the neutral mark and
            // offer the PR on GitHub without implying that it is ready to merge.
            title = "Checks unavailable"
            detail = "Verify on GitHub"
            step = .onGitHub
        } else if isApproved {
            mark = .passed
            title = "Ready to merge"
            if let details, details.access == .write { step = .merge }
        } else {
            title = "Waiting for reviews"
        }
    }
}

/// `.prbar`: where it stands, and what to do.
struct PullRequestBottomBar: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let pull: PullRequest

    var body: some View {
        let stand = PullRequestStand(page, pull)
        VStack(alignment: .leading, spacing: z(9)) {
            HStack(alignment: .top, spacing: z(7)) {
                StateMark(stand.mark).padding(.top, z(1))
                VStack(alignment: .leading, spacing: z(1)) {
                    Text(stand.title).font(KFont.weighted(12.5, 0.35))
                    if !stand.detail.isEmpty { Text(stand.detail).font(.system(size: z(11.5))).foregroundStyle(K.label2) }
                }
                .frame(maxWidth: .infinity, minHeight: z(32), alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                switch stand.step {
                case .merge: PrimaryButton(title: "Merge on GitHub", height: 26, fontSize: 12) { page.pulls?.openPage(pull.page) }.padding(.top, z(3))
                case .onGitHub: GhostButton(title: "Open on GitHub") { page.pulls?.openPage(pull.page) }.padding(.top, z(4))
                case .mergeBase:
                    GhostButton(title: "Merge \(pull.baseBranch.count > 14 ? "It In" : pull.baseBranch)…") { page.askToMergeBase() }
                        .disabled(repository.activity != nil || repository.isMidOperation)
                        .padding(.top, z(4))
                case .resolve: GhostButton(title: "Resolve…") { repository.openConflicts() }.padding(.top, z(4))
                case nil: EmptyView()
                }
            }
            .accessibilityElement(children: .contain)
            HStack(spacing: z(6)) {
                if page.canReview { ReviewButton(page: page, pull: pull) }
                if pull.isOpen {
                    if page.isCheckedOut { onItsBranch } else { CheckoutButton(repository: repository, page: page) }
                } else if let branch = page.mergedBranch, !page.canReview {
                    PanelBarButton(title: "Delete Local Branch") { repository.from("Pull request") { repository.deleteBranch(branch) } }
                        .disabled(repository.activity != nil)
                        .help("Deletes \(branch) on this Mac")
                } else {
                    // (There isn't room for both, or for the longer one beside a review that was begun: ⋯ has them all.)
                    PanelBarButton(title: "Show in Graph") { repository.showInGraph(pull, mergeCommit: page.details?.mergeCommit) }
                }
                Spacer(minLength: 0)
                PullRequestMoreMenu(repository: repository, page: page, pull: pull)
            }
        }
        .padding(EdgeInsets(top: z(10), leading: z(14), bottom: z(12), trailing: z(14)))
        .overlay(alignment: .top) { K.sep.frame(height: 1) }
    }

    /// You're on its branch: what's next there, or that you are.
    @ViewBuilder
    private var onItsBranch: some View {
        let ahead = repository.status.ahead, canMark = pull.isDraft && pull.isYours, canPush = ahead > 0 && repository.status.upstream != nil
        if canPush {
            PanelBarButton(title: "Push " + Formatters.count(ahead, "Commit", "Commits"), isMain: !page.canReview) { repository.from("Pull request") { repository.push() } }
                .disabled(repository.activity != nil || repository.isMidOperation)
        }
        if canMark {
            // (Beside a review that was begun and Push there's no room for it: it's in ⋯.)
            if !canPush || !page.canReview {
                PanelBarButton(title: "Ready for Review") { page.markReady() }.disabled(!page.canSend || page.sending.contains("ready"))
            }
        } else if ahead == 0, let branch = page.localBranch {
            HStack(spacing: z(5)) {
                Icon(Icons.check, size: 12)
                Text("On \(branch)").lineLimit(1).truncationMode(.middle)
            }
            .font(KFont.weighted(11.5, 0.35))
            .foregroundStyle(K.accentText)
            .padding(.horizontal, z(9))
            .frame(height: z(26))
            .background(RoundedRectangle(cornerRadius: z(7), style: .continuous).fill(K.accentSoft))
            .help("\(branch) is checked out")
        }
    }
}

/// `.hdco`: Check Out ▾, or Switch to Branch ▾ when it's here already.
private struct CheckoutButton: View {
    let repository: RepositoryModel
    let page: OpenPullRequest

    var body: some View {
        @Bindable var page = page
        PanelBarButton(title: page.localBranch == nil ? "Check Out" : "Switch to Branch") { page.isCheckingOut.toggle() } trailing: { Icon(Icons.chevronDown, size: 9) }
            .disabled(repository.activity != nil || repository.isMidOperation || page.pulls?.remote == nil)
            .popover(isPresented: $page.isCheckingOut, arrowEdge: .top) { CheckoutPopover(repository: repository, page: page) }
    }
}

/// A button of the bottom bar, 26 pt high.
struct PanelBarButton<Trailing: View>: View {
    let title: String
    var isMain = false
    let action: () -> Void
    @ViewBuilder var trailing: Trailing
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: z(5)) {
                Text(title).lineLimit(1).truncationMode(.tail)
                trailing
            }
            .font(isMain ? KFont.weighted(12, 0.35) : .system(size: z(12), weight: .semibold))
            .foregroundStyle(isMain ? .white : K.label)
            .padding(.horizontal, z(11))
            .frame(height: z(26))
            .background {
                if isMain {
                    RoundedRectangle(cornerRadius: z(7), style: .continuous).fill(K.accent).shadow(color: K.shadowCtl, radius: 0.75, y: 0.5)
                } else {
                    Color.clear.controlSurface(radius: z(7))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

extension PanelBarButton where Trailing == EmptyView {
    init(title: String, isMain: Bool = false, action: @escaping () -> Void) {
        self.init(title: title, isMain: isMain, action: action) { EmptyView() }
    }
}

/// `.rvb`: Review ▾, with how many comments wait to go out with it.
private struct ReviewButton: View {
    let page: OpenPullRequest
    let pull: PullRequest

    var body: some View {
        @Bindable var page = page
        let count = page.pendingComments.count
        // It's the thing to do when a review is waited for, or was begun.
        let isMain = pull.waitsOnYou || page.hasBegunReview
        PanelBarButton(title: "Review", isMain: isMain) { page.isReviewing.toggle() } trailing: {
            if count > 0 {
                Text(count.formatted())
                    .font(.system(size: z(10.5), weight: .bold))
                    .monospacedDigit()
                    .padding(.horizontal, z(4))
                    .frame(minWidth: z(16), minHeight: z(16))
                    .background(Capsule().fill(.white.opacity(0.3)))
                    .accessibilityLabel(Formatters.count(count, "comment", "comments"))
            }
            Icon(Icons.chevronDown, size: 9)
        }
        .fixedSize()
        .popover(isPresented: $page.isReviewing, arrowEdge: .top) {
            if let details = page.details { ReviewPopover(page: page, details: details) }
        }
    }
}

/// `⋯` in the bottom bar.
struct PullRequestMoreMenu: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let pull: PullRequest

    var body: some View {
        Menu {
            Button("Show in Graph") { repository.showInGraph(pull, mergeCommit: page.details?.mergeCommit) }
            let other = page.localBranch ?? page.pulls?.remoteBranch(of: pull)
            Button("Compare with Current Branch") { if let other { repository.leavePullRequests(); repository.compare(branch: other) } }
                .disabled(other == nil || page.isCheckedOut || repository.currentBranch == nil)
            Divider()
            if pull.isOpen, pull.isDraft, pull.isYours {
                Button("Ready for Review") { page.markReady() }.disabled(!page.canSend || page.sending.contains("ready"))
                Divider()
            }
            if let branch = page.mergedBranch {
                Button("Delete Local Branch") { repository.from("Pull request") { repository.deleteBranch(branch) } }.disabled(repository.activity != nil)
                Divider()
            }
            Button("Copy Link") { repository.copy(pull.page.absoluteString, toast: "Copied the link to #\(pull.number)") }
            Button("Copy Branch Name") { repository.copy(pull.headBranch, toast: "Copied \(pull.headBranch)") }
            Divider()
            Button("Open on GitHub") { page.pulls?.openPage(pull.page) }
            Button("Refresh") { page.refresh() }.disabled(page.isReading)
        } label: {
            Text("⋯")
                .font(.system(size: z(12), weight: .semibold))
                .foregroundStyle(K.label)
                .padding(.horizontal, z(11))
                .frame(height: z(26))
                .controlSurface(radius: z(7))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More about this pull request")
    }
}
