import KaernKit
import SwiftUI

// MARK: - Review

/// `.rvpop`: Comment, Approve or Request Changes, with the comments that go out with it.
struct ReviewPopover: View {
    let page: OpenPullRequest
    let details: PullRequestDetails

    var body: some View {
        let pending = page.pendingComments, decision = page.reviewDecision
        VStack(alignment: .leading, spacing: z(10)) {
            Text(verbatim: "Review #\(page.number)").font(KFont.weighted(13, 0.35))
            ComposerField(page: page, box: .review, written: page.reviewWords, placeholder: decision == .requestChanges ? "What should change?" : "Leave a comment",
                          minHeight: 76, maxHeight: 220, send: page.submitReview, leave: { page.isReviewing = false })
            VStack(alignment: .leading, spacing: z(2)) {
                ForEach(ReviewDecision.allCases, id: \.self) { kind in
                    let isOff = details.pull.isYours && kind != .comment
                    DecisionRow(title: Self.title(kind), text: isOff ? "Not on your own pull request." : Self.text(kind), isOn: decision == kind) { page.decision = kind }
                        .disabled(isOff)
                }
            }
            .padding(.horizontal, -z(6))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Review type")
            if !pending.isEmpty { PendingList(page: page, pending: pending) }
            if !details.isReviewComplete {
                HStack(spacing: z(6)) {
                    Spinner(size: 12)
                    Text("Loading the rest of your review…").font(.system(size: z(11.5))).foregroundStyle(K.label2)
                }
            }
            if let note = page.draftNote {
                Text("You can write it now. \(note).").font(.system(size: z(11.5))).foregroundStyle(K.label2).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: z(8)) {
                if details.pendingReview != nil {
                    Button("Discard…") { page.askToDiscardReview() }.disabled(!page.canEndReview)
                }
                Spacer(minLength: 0)
                if page.isSending(.review) { Spinner(size: 12) }
                Button("Cancel") { page.isReviewing = false }.keyboardShortcut(.cancelAction)
                Button("Submit Review", action: page.submitReview)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!page.canSubmitReview)
            }
            .controlSize(.regular)
        }
        .padding(EdgeInsets(top: z(14), leading: z(16), bottom: z(12), trailing: z(16)))
        .frame(width: z(360))
        .foregroundStyle(K.label)
        .onAppear {
            page.bringReviewWords()
            page.wantsFocus = .review
        }
    }

    private static func title(_ decision: ReviewDecision) -> String {
        switch decision {
        case .comment: "Comment"
        case .approve: "Approve"
        case .requestChanges: "Request Changes"
        }
    }

    private static func text(_ decision: ReviewDecision) -> String {
        switch decision {
        case .comment: "Feedback without approving."
        case .approve: "The changes look good to merge."
        case .requestChanges: "Something must change before it’s merged."
        }
    }
}

/// `.rvk`: one kind of review, with a radio button.
private struct DecisionRow: View {
    let title: String
    let text: String
    let isOn: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: z(8)) {
                ZStack {
                    if isOn {
                        Circle().fill(K.accent)
                        Circle().fill(.white).frame(width: z(5.5), height: z(5.5))
                    } else {
                        Circle().fill(K.field)
                        Circle().strokeBorder(K.label3, lineWidth: 1.2)
                    }
                }
                .frame(width: z(14), height: z(14))
                .padding(.top, z(1))
                VStack(alignment: .leading, spacing: z(1)) {
                    Text(title).font(KFont.weighted(12.5, 0.35))
                    Text(text).font(.system(size: z(11.5))).foregroundStyle(K.label2)
                }
                Spacer(minLength: 0)
            }
            .padding(z(6))
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverPlateStyle(radius: z(7)))
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// `.rvpl`: the comments that go out with the review. A click shows one in the changes, × takes it out.
private struct PendingList: View {
    let page: OpenPullRequest
    let pending: [(thread: ReviewThread, comment: HostingComment)]

    var body: some View {
        VStack(alignment: .leading, spacing: z(1)) {
            Text(pending.count == 1 ? "1 comment goes out with it" : "\(pending.count) comments go out with it")
                .font(KFont.weighted(12, 0.35))
                .padding(EdgeInsets(top: z(2), leading: z(6), bottom: z(4), trailing: z(6)))
            if pending.count > 4 { ScrollView { rows }.frame(height: z(176)) } else { rows }
        }
        .padding(z(6))
        .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.modBg))
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: z(1)) {
            ForEach(pending, id: \.comment.id) { thread, comment in
                HStack(spacing: z(2)) {
                    Button {
                        page.isReviewing = false
                        page.show(thread: thread)
                    } label: {
                        VStack(alignment: .leading, spacing: z(1)) {
                            Text(where: thread).font(.system(size: z(11.5), design: .monospaced))
                            Text(comment.markdown.split(whereSeparator: \.isNewline).first.map { $0.replacing("`", with: "") } ?? "").font(.system(size: z(12))).foregroundStyle(K.label2)
                        }
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, z(6))
                        .padding(.vertical, z(5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverPlateStyle(radius: z(6)))
                    .help("Show it in the changes")
                    Button { page.takeOut(comment, of: thread) } label: {
                        Icon(Icons.close, size: 10).foregroundStyle(K.label2).frame(width: z(24), height: z(24)).contentShape(Rectangle())
                    }
                    .buttonStyle(HoverPlateStyle(radius: z(6)))
                    .disabled(!page.canSend || page.isReviewEnding)
                    .help("Remove from the review")
                    .accessibilityLabel("Remove from the review")
                }
            }
        }
    }
}

private extension Text {
    /// "CalendarService.swift:31", "CalendarService.swift · file".
    init(where thread: ReviewThread) {
        guard !thread.isOnFile, let line = thread.line ?? thread.originalLine else {
            self.init("\(thread.name) · file")
            return
        }
        let first = thread.line == nil ? thread.originalFirstLine : thread.firstLine
        self.init(verbatim: "\(thread.name):" + (first.map { $0 < line ? "\($0)–\(line)" : "\(line)" } ?? "\(line)"))
    }
}

// MARK: - Asking for reviews

/// `.rqpop`: who is to review it. The people who know these files come first.
struct AskForReviewPopover: View {
    let page: OpenPullRequest
    let details: PullRequestDetails
    @State private var query = ""
    @FocusState private var isTyping: Bool

    private struct Row: Identifiable {
        var person: HostingPerson
        var why: String
        var isAsked: Bool
        var isAgain: Bool
        var id: String { person.login }
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: 0) {
            Text("Request a review").font(KFont.weighted(12.5, 0.35)).padding(.leading, z(2)).padding(.bottom, z(6))
            TextField("Type a name", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: z(12.5)))
                .focused($isTyping)
                .padding(.horizontal, z(8))
                .frame(height: z(26))
                .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(K.field)
                    .overlay(RoundedRectangle(cornerRadius: z(6), style: .continuous).strokeBorder(isTyping ? K.accent : K.sepStrong, lineWidth: isTyping ? 1 : 0.5)))
                // Return takes the first one a name found.
                .onSubmit {
                    guard !words.isEmpty, let first = rows.first(where: { !$0.isAsked }) else { return }
                    page.askForReview(first.person, again: first.isAgain)
                    query = ""
                }
                .onChange(of: query) { page.findPeople(matching: words) }
                .padding(.bottom, z(6))
            if rows.isEmpty {
                Text(page.people == nil && page.canSend ? "Looking for people…" : words.isEmpty ? "No one else can be asked here" : "No one matches “\(words)”")
                    .font(.system(size: z(12)))
                    .foregroundStyle(K.label2)
                    .padding(.horizontal, z(2))
                    .padding(.vertical, z(6))
            } else {
                Text(words.isEmpty ? (details.suggestions.isEmpty ? "People" : "Suggested") : "Matches")
                    .font(KFont.weighted(11, 0.35))
                    .foregroundStyle(K.label2)
                    .padding(.leading, z(2))
                    .padding(.bottom, z(2))
                ScrollView {
                    LazyVStack(spacing: 0) { ForEach(rows) { row($0) } }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: z(min(CGFloat(rows.count), 6.5) * 36))
            }
            if details.pull.isDraft {
                note("It’s a draft: the people you ask hear about it once it’s ready for review.")
            } else if let why = page.draftNote {
                note(why.replacing("Stays as a draft", with: "Nobody can be asked"))
            }
        }
        .padding(z(10))
        .frame(width: z(300))
        .foregroundStyle(K.label)
        .onAppear {
            isTyping = true
            if page.people == nil { page.findPeople() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: z(11.5))).foregroundStyle(K.label2).fixedSize(horizontal: false, vertical: true).padding(.top, z(6)).padding(.horizontal, z(2))
    }

    private var words: String { query.trimmingCharacters(in: .whitespaces) }

    /// Who is asked or has reviewed, who knows the files, then everyone else, without the author.
    private var rows: [Row] {
        var rows: [Row] = []
        func add(_ person: HostingPerson, _ why: String, isAsked: Bool = false, isAgain: Bool = false) {
            guard person.login != details.pull.author.login, !rows.contains(where: { $0.person.login == person.login }) else { return }
            guard words.isEmpty || person.login.localizedCaseInsensitiveContains(words) || person.displayName.localizedCaseInsensitiveContains(words) else { return }
            rows.append(Row(person: person, why: why, isAsked: isAsked, isAgain: isAgain))
        }
        for reviewer in details.pull.reviewers {
            let isAsked = reviewer.verdict == .requested
            add(reviewer.person, isAsked ? "Asked" : "Reviewed: " + PullRequestReviewerList.state(reviewer.verdict), isAsked: isAsked, isAgain: !isAsked)
        }
        for suggestion in details.suggestions {
            add(suggestion.person, suggestion.isAuthor ? "Changed these files before" : suggestion.isCommenter ? "Reviewed these files before" : suggestion.person.login)
        }
        for person in page.people ?? [] { add(person, person.login) }
        return rows
    }

    private func row(_ row: Row) -> some View {
        Button {
            if row.isAsked { page.takeBackRequest(to: row.person) } else { page.askForReview(row.person, again: row.isAgain) }
        } label: {
            HStack(spacing: z(8)) {
                CheckMark(isOn: row.isAsked)
                PersonAvatar(person: row.person)
                VStack(alignment: .leading, spacing: 0) {
                    Text(page.details?.title(of: row.person) ?? row.person.displayName).font(KFont.weighted(12.5, 0.35))
                    Text(row.why).font(.system(size: z(11.5))).foregroundStyle(K.label2)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, z(6))
            .frame(height: z(36))
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverPlateStyle(radius: z(7)))
        .disabled(!page.canSend || page.sending.contains("ask:" + row.person.login))
        .accessibilityAddTraits(row.isAsked ? .isSelected : [])
    }
}

// MARK: - Checking out

/// `.copop`: which local branch it gets, and what happens to uncommitted changes.
struct CheckoutPopover: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    @State private var name = ""
    @State private var isValid = true
    @State private var stashes = true
    /// How many commits the branch that's here misses; `nil`: not known.
    @State private var behind: Int?
    @FocusState private var isTyping: Bool

    var body: some View {
        let existing = page.localBranch, isExisting = existing == trimmed && existing != nil
        let isTaken = !isExisting && repository.refs.localBranch(named: trimmed) != nil
        let isBad = !isValid || isTaken, changes = repository.status.entries.count
        VStack(alignment: .leading, spacing: z(6)) {
            Text(isExisting ? "Switch to" : "Check out as").font(KFont.weighted(11.5, 0.35)).foregroundStyle(K.label2)
            TextField("Branch name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: z(12), design: .monospaced))
                .focused($isTyping)
                .padding(.horizontal, z(8))
                .frame(height: z(26))
                .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(K.field)
                    .overlay(RoundedRectangle(cornerRadius: z(6), style: .continuous)
                        .strokeBorder(isBad && !trimmed.isEmpty ? K.err : isTyping ? K.accent : K.sepStrong, lineWidth: isTyping || isBad ? 1 : 0.5)))
                .onSubmit { if !isBad, !trimmed.isEmpty { checkOut(isExisting) } }
            Text(message(isExisting: isExisting, isTaken: isTaken))
                .font(.system(size: z(11)))
                .lineSpacing(z(2))
                .foregroundStyle(isBad && !trimmed.isEmpty ? K.err : K.label2)
                .fixedSize(horizontal: false, vertical: true)
            if changes > 0 {
                Toggle(isOn: $stashes) {
                    Text(changes == 1 ? "Stash my uncommitted change first" : "Stash my \(changes.formatted()) uncommitted changes first").font(.system(size: z(12)))
                }
                .toggleStyle(.checkbox)
                .padding(.top, z(4))
            }
            HStack(spacing: z(8)) {
                Spacer(minLength: 0)
                Button("Cancel") { page.isCheckingOut = false }.keyboardShortcut(.cancelAction)
                Button(isExisting ? "Switch to Branch" : "Check Out") { checkOut(isExisting) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isBad || trimmed.isEmpty)
            }
            .controlSize(.regular)
            .padding(.top, z(6))
        }
        .padding(EdgeInsets(top: z(14), leading: z(16), bottom: z(12), trailing: z(16)))
        .frame(width: z(340))
        .foregroundStyle(K.label)
        .onAppear {
            name = page.branchName
            isTyping = true
        }
        .task { await count() }
        .task(id: name) {
            guard !trimmed.isEmpty else { return }
            let valid = await repository.isValidBranchName(trimmed)
            // (The name was typed on meanwhile: that name's own check answers.)
            if !Task.isCancelled { isValid = valid }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func message(isExisting: Bool, isTaken: Bool) -> String {
        guard let pull = page.pull, let remote = page.pulls?.remote?.address else { return "" }
        if trimmed.isEmpty { return "Name the local branch." }
        if !isValid { return "Branch names can’t have spaces, ~ ^ : ? * [ \\ or “..”, or start with - or /." }
        if isTaken { return "There’s a branch named “\(trimmed)” already." }
        if isExisting {
            let pulls = behind.map { $0 == 0 ? "." : " and pulls \(Formatters.count($0, "new commit", "new commits"))." } ?? " and pulls its new commits, if there are any."
            return "\(trimmed) is already here. Kaern switches to it" + pulls
        }
        return pull.isFromFork ? "Fetches pull/\(pull.number)/head from \(remote) into a new branch. No remote is added for \(pull.headOwner ?? "the")’s fork."
            : "Tracks \(remote)/\(pull.headBranch), so you can push fixes to the pull request."
    }

    /// Whether the branch that's here misses some of the pull request's commits.
    private func count() async {
        guard let branch = page.localBranch, let tip = repository.refs.localBranch(named: branch)?.target, let head = page.pull?.headCommit, let git = repository.repository,
              (try? await git.missingCommits([head]))?.isEmpty == true else { return }
        behind = await git.mergeBase(tip, head) == tip ? await git.countCommits(from: tip, to: head) : 0
    }

    private func checkOut(_ isExisting: Bool) {
        guard let pull = page.pull, let remote = page.pulls?.remote?.address else { return }
        page.isCheckingOut = false
        repository.from("Pull request") {
            repository.checkOut(pull, as: trimmed, existing: isExisting, stashing: stashes && !repository.status.entries.isEmpty, remote: remote)
        }
    }
}
