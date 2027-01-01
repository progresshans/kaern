import KaernKit
import SwiftUI

// MARK: - Under a box

/// `.thra`: the row under a box: why it can't be sent now or how it's sent, and the buttons.
struct ComposerActions<Buttons: View>: View {
    let page: OpenPullRequest
    let box: OpenPullRequest.Box
    /// Said while it can be sent.
    var hint: String?
    @ViewBuilder var buttons: Buttons

    var body: some View {
        HStack(spacing: z(8)) {
            if page.isSending(box) {
                Spinner(size: 12)
                Text("Sending…")
            } else if let text = page.draftNote ?? hint {
                Text(text)
            }
            Spacer(minLength: 0)
            buttons
        }
        .font(.system(size: z(11.5)))
        .foregroundStyle(K.label2)
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

/// `.tcmp`: the comment box at the end of the conversation.
struct CommentComposer: View {
    let page: OpenPullRequest
    let details: PullRequestDetails

    var body: some View {
        HStack(alignment: .top, spacing: z(12)) {
            PersonAvatar(person: details.viewer, size: 28).padding(.top, z(3))
            if page.canComment {
                VStack(alignment: .leading, spacing: z(8)) {
                    ComposerField(page: page, box: .comment, written: page.comment, placeholder: "Leave a comment", minHeight: 76,
                                  send: page.postComment, leave: leaveBox)
                    ComposerActions(page: page, box: .comment, hint: "Markdown and @mentions work · ⌘↩ sends") {
                        PrimaryButton(title: "Comment", action: page.postComment)
                            .disabled(page.comment.isBlank || !page.canSend || page.isSending(.comment))
                    }
                }
            } else {
                Text("This conversation is locked: only people who can write to the repository can comment.")
                    .font(.system(size: z(12.5)))
                    .foregroundStyle(K.label2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: z(34))
            }
        }
        .padding(.top, z(18))
        .overlay(alignment: .top) { K.sep.frame(height: 1) }
        .padding(.top, z(4))
    }

    /// Esc in a box that's always there: it keeps its text and lets the keyboard go.
    private func leaveBox() { NSApp.keyWindow?.makeFirstResponder(nil) }
}

/// `.thf`: under a conversation: the box for an answer, and Resolve.
struct ThreadFooter: View {
    let page: OpenPullRequest
    let thread: ReviewThread

    var body: some View {
        let canReply = thread.canReply && page.canComment, canTurn = thread.isResolved ? thread.canReopen : thread.canResolve
        if thread.isPending {
            Text("Goes out with your review.")
                .font(.system(size: z(11.5)))
                .foregroundStyle(K.label2)
                .modifier(Bar())
        } else if canReply, page.replyingTo == thread.id, let written = page.replies[thread.id] {
            ReplyBox(page: page, thread: thread, written: written).modifier(Bar())
        } else if canReply || canTurn {
            HStack(spacing: z(8)) {
                if canReply { ReplyRow(page: page, thread: thread) } else { Spacer(minLength: 0) }
                if canTurn {
                    GhostButton(title: thread.isResolved ? "Unresolve" : "Resolve") { page.setResolved(!thread.isResolved, thread) }
                        .disabled(!page.canSend)
                }
            }
            .modifier(Bar())
        }
    }

    private struct Bar: ViewModifier {
        func body(content: Content) -> some View {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: z(8), leading: z(12), bottom: z(8), trailing: z(10)))
                .background(K.alt)
                .overlay(alignment: .top) { K.sep.frame(height: 1) }
        }
    }
}

/// `.thrr`: looks like a field, and opens the box. An answer that was begun shows its first line.
private struct ReplyRow: View {
    let page: OpenPullRequest
    let thread: ReviewThread

    var body: some View {
        let begun = page.replies[thread.id]?.firstLine
        Button { page.reply(in: thread) } label: {
            HStack(spacing: z(6)) {
                if begun != nil { WordChip(text: "Draft", look: .draft) }
                Text(begun ?? "Reply…").lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: z(12.5)))
            .foregroundStyle(begun == nil ? K.label2 : K.label)
            .padding(.horizontal, z(9))
            .frame(height: z(26))
            .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(K.field))
            .overlay(RoundedRectangle(cornerRadius: z(6), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reply")
        .accessibilityValue(begun ?? "")
    }
}

private struct ReplyBox: View {
    let page: OpenPullRequest
    let thread: ReviewThread
    let written: WrittenText

    var body: some View {
        let box = OpenPullRequest.Box.reply(thread.id)
        VStack(alignment: .leading, spacing: z(8)) {
            ComposerField(page: page, box: box, written: written, placeholder: "Reply…",
                          send: { page.sendReply(in: thread) }, leave: { page.replyingTo = nil })
            ComposerActions(page: page, box: box) {
                GhostButton(title: "Cancel") { page.discardReply(in: thread) }.disabled(page.isSending(box))
                PrimaryButton(title: page.details?.pendingReview == nil ? "Reply" : "Add to Review") { page.sendReply(in: thread) }
                    .disabled(written.isBlank || !page.canSend || page.isSending(box) || page.isReviewEnding)
            }
        }
    }
}

/// `.cedit`: a comment's text, to be changed.
struct EditBox: View {
    let page: OpenPullRequest
    let comment: HostingComment
    let place: HostingCommentPlace
    let written: WrittenText

    var body: some View {
        let box = OpenPullRequest.Box.edit(comment.id)
        VStack(alignment: .leading, spacing: z(8)) {
            ComposerField(page: page, box: box, written: written, placeholder: place == .description ? "No description" : "Leave a comment", minHeight: 92,
                          send: { page.update(comment, place) }, leave: { page.leaveEditing(comment) })
            ComposerActions(page: page, box: box) {
                GhostButton(title: "Cancel") { page.discardEdit(comment) }.disabled(page.isSending(box))
                PrimaryButton(title: place == .description ? "Update Description" : "Update Comment") { page.update(comment, place) }
                    .disabled((written.isBlank && place != .description) || !page.canSend || page.isSending(box))
            }
        }
    }
}

// MARK: - What can be done with a comment

/// `.cmb`: ⋯ on a comment: reactions, Quote Reply, Copy Link, and for the ones you may change Edit and Delete….
///
/// Not a `Menu`, nor are the others on a comment `Button`s: a conversation has hundreds of them, and those were most of what
/// showing it cost (`plainPress`).
struct CommentMenu: View {
    let page: OpenPullRequest
    let comment: HostingComment
    let place: HostingCommentPlace
    var thread: ReviewThread?
    @State private var hovering = false
    @State private var anchor = MenuAnchor()

    var body: some View {
        Icon(Icons.dots, size: 14)
            .foregroundStyle(hovering ? K.label : K.label2)
            .frame(width: z(22), height: z(20))
            .background(RoundedRectangle(cornerRadius: z(5), style: .continuous).fill(hovering ? K.hover : .clear))
            .background { if hovering { MenuAnchorView(anchor: anchor) } }
            .plainPress(size: CGSize(width: z(22), height: z(20)), action: showMenu)
            .onHover { hovering = $0 }
            .accessibilityLabel("More about this comment")
            .debugFrame("comment " + comment.id)
    }

    /// Under the button, its right edge at the button's.
    private func showMenu() {
        let menu = ContextMenus.commentMenu(comment, place, thread, page)
        if let view = anchor.view, view.window != nil {
            menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.width - menu.size.width, y: -4), in: view)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}

extension HostingReaction.Kind {
    var name: String {
        switch self {
        case .thumbsUp: "Thumbs Up"
        case .thumbsDown: "Thumbs Down"
        case .laugh: "Laugh"
        case .hooray: "Hooray"
        case .confused: "Confused"
        case .heart: "Heart"
        case .rocket: "Rocket"
        case .eyes: "Eyes"
        }
    }
}

// MARK: - On lines

/// A comment on lines that isn't sent: its box while it's written, one row that leads back to it after.
struct LineCommentView: View {
    let page: OpenPullRequest
    let id: UUID

    var body: some View {
        if let line = page.lineDrafts.first(where: { $0.id == id }), let written = page.lineTexts[id] {
            if page.composing == id { LineComposer(page: page, line: line, written: written) } else { LineDraftRow(page: page, line: line, written: written) }
        }
    }
}

extension PullRequestDraft.OnLines {
    /// "line 31", "lines 27–31", "old line 8", "this file".
    var title: String {
        guard let line else { return "this file" }
        return (side == .old ? "old " : "") + (isRange ? "lines \(firstLine ?? line)–\(line)" : "line \(line)")
    }

    var isRange: Bool { line.map { last in firstLine.map { $0 < last } ?? false } ?? false }

    /// The same, with the commit when its lines aren't the ones that show: "line 31 of 1a2b3c4".
    func title(on page: OpenPullRequest) -> String { page.isBehind(self) ? "\(title) of \(countedIn.prefix(7))" : title }
}

/// `.thr.lcmp`: the box under the lines it's about.
private struct LineComposer: View {
    let page: OpenPullRequest
    let line: PullRequestDraft.OnLines
    let written: WrittenText

    var body: some View {
        let id = line.id, box = OpenPullRequest.Box.lines(id)
        let hasReview = page.details?.pendingReview != nil, canReview = page.isOpen, title = line.title(on: page)
        let isStuck = written.isBlank || !page.canSend || page.isSending(box) || page.isReviewEnding
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: z(8)) {
                Text("Comment on " + title).fontWeight(.semibold).foregroundStyle(K.label)
                Spacer(minLength: 0)
                if page.isBehind(line) {
                    // (One of the last commit is behind when the changes begin somewhere else by now, and GitHub has no others for it.)
                    let isLost = hasReview || line.commit == page.details?.pull.headCommit
                    Text(isLost ? "Changed since, so this goes on the file" : canReview ? "Changed since: in a review this goes on the file" : "Changed since").font(.system(size: z(11.5)))
                } else if line.line != nil {
                    Text(line.isRange ? "⇧-click a + to change the range" : "⇧-click another + to add lines").font(.system(size: z(11.5)))
                }
            }
            .font(.system(size: z(12)))
            .foregroundStyle(K.label2)
            .lineLimit(1)
            .padding(.leading, z(12))
            .padding(.trailing, z(10))
            .frame(height: z(34))
            .background(K.alt)
            .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
            VStack(alignment: .leading, spacing: z(8)) {
                ComposerField(page: page, box: box, written: written, placeholder: "Leave a comment", minHeight: 76,
                              send: { page.post(id, inReview: canReview) }, leave: page.leaveLines)
                ComposerActions(page: page, box: box) {
                    GhostButton(title: "Cancel") { page.discardLines(id) }.disabled(page.isSending(box))
                    // With a review begun, GitHub takes comments on lines only into it.
                    if !hasReview {
                        if canReview {
                            GhostButton(title: "Add Single Comment") { page.post(id, inReview: false) }.disabled(isStuck)
                        } else {
                            PrimaryButton(title: "Add Single Comment") { page.post(id, inReview: false) }.disabled(isStuck)
                        }
                    }
                    if canReview || hasReview {
                        PrimaryButton(title: hasReview ? "Add to Review" : "Start a Review") { page.post(id, inReview: true) }.disabled(isStuck)
                    }
                }
            }
            .padding(EdgeInsets(top: z(10), leading: z(12), bottom: z(12), trailing: z(12)))
        }
        .background(K.content)
        .clipShape(RoundedRectangle(cornerRadius: z(8), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comment on " + title)
    }
}

/// `.lcdr`: a comment that was left with something in it.
struct LineDraftRow: View {
    let page: OpenPullRequest
    let line: PullRequestDraft.OnLines
    let written: WrittenText
    /// Its lines, or its file, aren't in the changes anymore.
    var isStray = false

    var body: some View {
        let first = written.firstLine ?? ""
        HStack(spacing: z(8)) {
            WordChip(text: "Draft", look: .draft)
            HStack(spacing: z(6)) {
                Text(isStray ? line.place : place).fontWeight(.semibold).fixedSize()
                Text(first).foregroundStyle(K.label2).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GhostButton(title: "Discard") { page.discardLines(line.id) }
            if isStray {
                PrimaryButton(title: "Copy Text") { page.pulls?.repository?.copy(written.text, toast: "Copied the draft") }
            } else {
                PrimaryButton(title: "Resume") { page.resume(line.id) }
            }
        }
        .font(.system(size: z(12)))
        .lineLimit(1)
        .padding(EdgeInsets(top: z(6), leading: z(10), bottom: z(6), trailing: z(8)))
        .frame(minHeight: z(38))
        .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.content))
        .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, style: StrokeStyle(lineWidth: 1, dash: [z(3), z(3)])))
        .accessibilityElement(children: .contain)
    }

    private var place: String {
        guard line.line != nil else { return "On this file" }
        let title = line.title(on: page)
        return title.prefix(1).uppercased() + title.dropFirst()
    }
}
