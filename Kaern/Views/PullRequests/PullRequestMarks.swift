import KaernKit
import SwiftUI

// A pull request where its branch is: on the branch's row in the sidebar, on its label in the graph, and beside the branch in the
// toolbar.

/// `.lpr`: a branch's pull request, by its icon in the color of where it stands. A click opens it; in the graph, resting on it
/// shows what it is.
struct BranchPullRequestIcon: View {
    let pull: PullRequest
    /// On a label that's filled with its color: the icon stands on a white disc.
    var isOnColor = false
    var showsCard = false
    let open: () -> Void
    @State private var isResting = false
    @State private var restTimer: Task<Void, Never>?

    var body: some View {
        let isShown = isShown
        Icon(Icons.pullRequest(1.5), size: 12)
            .foregroundStyle(pull.standing.color)
            .padding(isOnColor ? z(2) : 0)
            .background { if isOnColor { Circle().fill(.white) } }
            .padding(.trailing, isOnColor ? -z(3) : 0)
            .contentShape(Rectangle())
            // After the row's own click, which picks its commit: the pull request is what stays.
            .onTapGesture { DispatchQueue.main.async { open() } }
            .pointerStyle(.link)
            .onHover { isOver in
                guard showsCard else { return }
                restTimer?.cancel()
                restTimer = Task {
                    try? await Task.sleep(for: .milliseconds(isOver ? 350 : 120))
                    if !Task.isCancelled { isResting = isOver }
                }
            }
            .popover(isPresented: Binding(get: { isShown }, set: { isResting = $0 }), arrowEdge: .bottom) { PullRequestCard(pull: pull) }
            .help(showsCard ? "" : "Pull request #\(pull.number) · \(pull.line)")
            .accessibilityLabel("Pull request #\(pull.number), \(pull.line)")
            .accessibilityAddTraits(.isButton)
            .debugFrame((showsCard ? "labelPull " : "rowPull ") + "\(pull.number)")
    }

    private var isShown: Bool {
        #if DEBUG
        // Test windows get no hover: the driver shows it (`pulls card <n>`).
        if showsCard, DebugPullRequestCard.shared.number == pull.number { return true }
        #endif
        return isResting
    }
}

#if DEBUG
@Observable
final class DebugPullRequestCard {
    static let shared = DebugPullRequestCard()
    var number: Int?
}
#endif

/// `.hcard`: what a pull request is, at a glance.
private struct PullRequestCard: View {
    let pull: PullRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PullRequestCardHead(pull: pull)
            HStack(spacing: z(6)) {
                Text("Checks").foregroundStyle(K.label2)
                PullRequestChecksLabel(checks: pull.checks)
            }
            .padding(.top, z(8))
            HStack(spacing: z(6)) {
                Text("Review").foregroundStyle(K.label2)
                Text(pull.review.title)
            }
            .padding(.top, z(2))
            Text("Click to open it")
                .font(.system(size: z(11)))
                .foregroundStyle(K.label2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, z(7))
                .overlay(alignment: .top) { K.sep.frame(height: 1) }
                .padding(.top, z(8))
        }
        .font(.system(size: z(12), weight: .medium))
        .foregroundStyle(K.label)
        .padding(EdgeInsets(top: z(10), leading: z(12), bottom: z(9), trailing: z(12)))
        .frame(width: z(300), alignment: .leading)
    }
}

/// The first lines of a card or a popover about a pull request: where it stands, its number, its title, from where into what.
private struct PullRequestCardHead: View {
    let pull: PullRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: z(6)) {
                Icon(pull.standing.icon, size: 12).foregroundStyle(pull.standing.color)
                Text(verbatim: "#\(pull.number)").font(.system(size: z(12), design: .monospaced))
                WordChip(text: pull.state == .merged ? "Merged" : pull.state == .closed ? "Closed" : pull.isDraft ? "Draft" : "Open",
                         look: pull.state == .merged ? .merged : pull.state == .closed ? .closed : pull.isDraft ? .draft : .open)
                Spacer(minLength: 0)
                Text(pull.ended.map { (pull.state == .merged ? "merged " : "closed ") + Formatters.shortRelative($0, now: .now) } ?? "updated " + Formatters.shortRelative(pull.updated, now: .now))
            }
            .font(.system(size: z(12)))
            .foregroundStyle(K.label2)
            Text(pull.title)
                .font(KFont.weighted(13, 0.35))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, z(5))
            Text("\(pull.headLabel) → \(pull.baseBranch)")
                .font(.system(size: z(11), design: .monospaced))
                .foregroundStyle(K.label2)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, z(3))
        }
    }
}

// MARK: - The toolbar

/// `.qtb`: the checked-out branch's pull request, beside the branch: where it stands and its number, and a click for more.
struct PullRequestToolbarButton: View {
    let repository: RepositoryModel
    let pull: PullRequest
    /// Where there's little room only the mark shows.
    var isSmall = false
    @State private var hovering = false
    @State private var page: OpenPullRequest?
    @Environment(\.toolbarShowsText) private var showsText

    var body: some View {
        Button { page = repository.pullRequests.look(at: pull) } label: {
            VStack(spacing: z(showsText ? 3 : 0)) {
                HStack(spacing: z(5)) {
                    Icon(pull.standing.icon, size: 12).foregroundStyle(pull.standing.color)
                    if !isSmall {
                        Text(verbatim: "#\(pull.number)").font(.system(size: z(12.5), weight: .semibold)).monospacedDigit().foregroundStyle(K.label)
                    }
                }
                .frame(height: showsText ? z(17) : nil)
                if showsText { Text("Pull Request").font(.system(size: z(10))).foregroundStyle(K.label2) }
            }
            .padding(.leading, z(7))
            .padding(.trailing, z(isSmall ? 7 : 9))
            .frame(maxHeight: showsText ? z(40) : .infinity)
            .background(RoundedRectangle(cornerRadius: z(7), style: .continuous).fill(hovering || page != nil ? K.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .toolbarTooltip(name: "Pull request #\(pull.number) · \(pull.line)", shortcut: nil, hovering: $hovering)
        .accessibilityLabel("Pull request #\(pull.number), \(pull.line)")
        .popover(isPresented: Binding(get: { page != nil }, set: { if !$0 { page = nil } }), arrowEdge: .bottom) {
            if let page { PullRequestToolbarPopover(repository: repository, page: page, row: pull) { self.page = nil } }
        }
        .debugFrame("toolbarPull")
        #if DEBUG
        .onChange(of: DebugPullRequestCard.shared.number) { _, number in if number == 0 { page = repository.pullRequests.look(at: pull) } else if number == nil { page = nil } }
        #endif
    }
}

/// `.qpop`: its checks and reviews, and the way to its page.
private struct PullRequestToolbarPopover: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let row: PullRequest
    let close: () -> Void

    var body: some View {
        let pull = page.pull ?? row, checks = page.checks ?? []
        VStack(alignment: .leading, spacing: 0) {
            PullRequestCardHead(pull: pull)
            head("Checks") { PullRequestChecksLabel(checks: pull.checks) }
            // The ones to look at first, and not a list to scroll through: the page has all of them.
            let sorted = PullRequestCheckList.sorted(checks), shown = sorted.prefix(sorted.count > 8 ? 7 : 8)
            ForEach(shown) { check in
                HStack(spacing: z(8)) {
                    StateMark(check.outcome)
                    Text(check.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(PullRequestCheckList.state(check)).font(.system(size: z(11))).foregroundStyle(check.outcome == .failed ? K.err : K.label2).lineLimit(1).fixedSize()
                }
                .frame(minHeight: z(24))
            }
            if sorted.count > shown.count {
                Text("\(sorted.count - shown.count) more").font(.system(size: z(11.5))).foregroundStyle(K.label2).frame(minHeight: z(22)).padding(.leading, z(22))
            } else if checks.isEmpty, page.details == nil, (pull.checks?.total ?? 0) > 0 {
                HStack(spacing: z(8)) {
                    Spinner(size: 12)
                    Text("Loading the checks…").foregroundStyle(K.label2)
                }
                .frame(minHeight: z(24))
            }
            head("Reviews") { Text(pull.review.title).foregroundStyle(K.label2).fontWeight(.regular) }
            HStack(spacing: z(6)) {
                if !page.failedRuns.isEmpty {
                    GhostButton(title: "Re-run Failed") { page.rerunFailedChecks() }.disabled(!page.canSend || page.sending.contains("rerun"))
                }
                Spacer(minLength: 0)
                GhostButton(title: "Open on GitHub") {
                    close()
                    repository.pullRequests.openPage(pull.page)
                }
                PrimaryButton(title: "Show Pull Request") {
                    close()
                    repository.pullRequests.open(pull)
                }
            }
            .padding(.top, z(10))
            .overlay(alignment: .top) { K.sep.frame(height: 1) }
            .padding(.top, z(12))
        }
        .font(.system(size: z(12.5)))
        .foregroundStyle(K.label)
        .padding(z(14))
        .frame(width: z(376), alignment: .leading)
    }

    private func head(_ title: String, @ViewBuilder _ summary: () -> some View) -> some View {
        HStack(spacing: z(6)) {
            Text(title).foregroundStyle(K.label2)
            Spacer(minLength: 0)
            summary()
        }
        .font(KFont.weighted(11.5, 0.35))
        .padding(.top, z(12))
        .padding(.bottom, z(3))
    }
}
