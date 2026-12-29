import KaernKit
import SwiftUI

/// A pull request in the center: its conversation, or its changes. What it is, its files and what to do are in the right
/// panel (`PullRequestPanel`), the same for both.
struct PullRequestPageView: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    /// The right panel is away: the bar says which pull request this is, with the way back to the panel.
    let isPanelHidden: Bool
    let showPanel: () -> Void
    /// The changes were looked at: their view stays, with its place in them.
    @State private var hasShownChanges = false

    var body: some View {
        VStack(spacing: 0) {
            bar
            if let details = page.details {
                if let notice { PullRequestNoticeBand(notice: notice, readAt: page.readAt, isPage: true) }
                ZStack {
                    let showsChanges = page.side == .changes
                    PullRequestConversationView(repository: repository, page: page, details: details)
                        .modifier(KeptSide(isShown: !showsChanges))
                    if hasShownChanges || showsChanges {
                        PullRequestChangesView(repository: repository, page: page) {
                            if isPanelHidden { showPanel() }
                            page.isReviewing = true
                        }
                            .modifier(KeptSide(isShown: showsChanges))
                    }
                }
                .onChange(of: page.side, initial: true) { if page.side == .changes { hasShownChanges = true } }
            } else if let notice {
                PullRequestNoticePage(notice: notice.forPage(page.number, tryAgain: { page.refresh() }, showList: { page.pulls?.showList() }))
            } else {
                PullRequestPageSkeleton()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(K.content)
        .environment(\.openHostingLink, HostingLinks(page: page))
        .onChange(of: page.number) { hasShownChanges = false }
    }

    private var notice: PullRequestNotice? {
        guard let pulls = page.pulls, let source = pulls.source else { return nil }
        return PullRequestNotice(pulls: pulls, source: source, page: page)
    }

    // MARK: The bar

    /// What of the bar there's room for.
    private struct Look: Hashable {
        /// "Pull Requests" beside the arrow back.
        var back = true
        /// With the panel away: the pull request's title, and where it stands in words, not only its mark.
        var title = false
        var standing = false
        var step = false
        var scope = false
    }

    /// From everything to the least: the first that fits is shown.
    private var looks: [Look] {
        switch (page.side, isPanelHidden) {
        case (.conversation, false): [Look(), Look(back: false)]
        case (.conversation, true): [Look(title: true, standing: true), Look(standing: true), Look(), Look(back: false)]
        case (.changes, false): [Look(step: true, scope: true), Look(scope: true), Look(back: false, scope: true), Look(back: false)]
        // Without the panel's list, ‹ › are the way from file to file.
        case (.changes, true): [Look(title: true, standing: true, step: true, scope: true), Look(standing: true, step: true, scope: true),
                                Look(step: true, scope: true), Look(step: true), Look(back: false, step: true)]
        }
    }

    private var bar: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(looks, id: \.self) { bar($0) }
        }
        .padding(.leading, z(8))
        .padding(.trailing, z(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: z(44))
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
        .background {
            // Esc, once: every one of the looks has the button.
            Button("") { page.pulls?.showList() }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.plain)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func bar(_ look: Look) -> some View {
        @Bindable var page = page
        let files = page.files.isEmpty ? page.details?.fileCount : page.files.count
        return HStack(spacing: z(10)) {
            Button { page.pulls?.showList() } label: {
                HStack(spacing: z(3)) {
                    Icon(Icons.arrowLeft, size: 12)
                    if look.back { Text("Pull Requests").font(.system(size: z(13), weight: .semibold)).lineLimit(1).fixedSize() }
                }
                .foregroundStyle(K.accentText)
                .padding(.leading, z(look.back ? 5 : 8))
                .padding(.trailing, z(look.back ? 10 : 8))
                .frame(height: z(28))
                .contentShape(Rectangle())
            }
            .buttonStyle(AccentPlateStyle())
            .help("Back to the pull requests")
            .accessibilityLabel("Pull Requests")
            CountSegments(choices: [
                .init(value: .conversation, title: "Conversation", count: page.commentCount > 0 ? page.commentCount : nil),
                .init(value: .changes, title: "Changes", count: files),
            ], selection: $page.side, label: "What of the pull request shows")
            if look.title, let pull = page.pull {
                HStack(alignment: .firstTextBaseline, spacing: z(6)) {
                    Text("#\(pull.number)").font(.system(size: z(12), design: .monospaced)).foregroundStyle(K.label2).fixedSize()
                    Text(pull.title).font(.system(size: z(12.5), weight: .semibold)).lineLimit(1).truncationMode(.tail)
                }
                // It's cut before it goes.
                .frame(minWidth: z(120), idealWidth: z(120), maxWidth: .infinity, alignment: .leading)
                .help(pull.title)
            } else {
                Spacer(minLength: 0)
            }
            if page.side == .changes { PullRequestChangesControls(page: page, showsStep: look.step, showsScope: look.scope) }
            if isPanelHidden, let pull = page.pull { panelButton(pull, inWords: look.standing) }
        }
    }

    /// `.fchip`: where the pull request stands, and the way back to the panel that says the rest.
    private func panelButton(_ pull: PullRequest, inWords: Bool) -> some View {
        let stand = PullRequestStand(pull, page.details, files: page.files)
        return Button(action: showPanel) {
            HStack(spacing: z(6)) {
                StateMark(stand.mark)
                if inWords { Text(stand.title).lineLimit(1).fixedSize() }
                Icon(Icons.details, size: 13).foregroundStyle(K.label2)
            }
            .font(.system(size: z(12), weight: .semibold))
            .foregroundStyle(K.label)
            .padding(.horizontal, z(9))
            .frame(height: z(24))
            .overlay(PillBorder(height: 24))
            .contentShape(Capsule())
        }
        .buttonStyle(HoverPlateStyle(radius: z(12)))
        .help(stand.title + " · show the panel with the files and what to do")
        .accessibilityLabel(stand.title + ". Show the panel")
    }
}

/// One of two sides that are both there, so each keeps its place while the other shows.
private struct KeptSide: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .disabled(!isShown)
            .accessibilityHidden(!isShown)
    }
}

/// The first look at a pull request: it's on its way.
private struct PullRequestPageSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: z(16)) {
            HStack(alignment: .top, spacing: z(12)) {
                Circle().fill(K.hover).frame(width: z(28), height: z(28)).padding(.top, z(3))
                VStack(alignment: .leading, spacing: z(11)) {
                    bar(0.76)
                    bar(0.58)
                    bar(0.4)
                }
                .padding(EdgeInsets(top: z(46), leading: z(12), bottom: z(16), trailing: z(12)))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .top) { K.alt.frame(height: z(34)).overlay(alignment: .bottom) { K.sep.frame(height: 1) } }
                .clipShape(RoundedRectangle(cornerRadius: z(8), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 1))
            }
            ForEach([0.46, 0.34], id: \.self) { width in
                HStack(spacing: z(10)) {
                    Circle().fill(K.hover).frame(width: z(24), height: z(24))
                    bar(width)
                }
                .padding(.leading, z(42))
            }
        }
        .padding(EdgeInsets(top: z(20), leading: z(24), bottom: z(24), trailing: z(24)))
        .frame(maxWidth: z(850))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement()
        .accessibilityLabel("Loading the pull request")
    }

    private func bar(_ part: CGFloat) -> some View {
        GeometryReader { room in RoundedRectangle(cornerRadius: z(4)).fill(K.hover).frame(width: room.size.width * part) }.frame(height: z(11))
    }
}
