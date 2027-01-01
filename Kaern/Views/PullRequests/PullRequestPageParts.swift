import KaernKit
import SwiftUI

// MARK: - People and marks

/// `.avl`: a person's initials on their color.
struct PersonAvatar: View {
    let person: HostingPerson
    var size: CGFloat = 20

    var body: some View {
        Text(person.initials)
            .font(.system(size: z(size == 28 ? 11 : 8.5), weight: .bold))
            .foregroundStyle(.white)
            .frame(width: z(size), height: z(size))
            .background(Circle().fill(AvatarPalette.color(for: person.login)))
            .accessibilityHidden(true)
    }
}

/// `.ci`: how a check, a review or a pull request stands, as a small mark.
struct StateMark: View {
    enum Kind {
        case passed, failed, running, waiting
        /// Dots: a review is asked for, changes are requested, approved, only a comment.
        case asked, changesRequested, approved, commented
    }

    let kind: Kind

    init(_ kind: Kind) { self.kind = kind }

    var body: some View {
        Group {
            switch kind {
            case .passed: Icon(Icons.prReady, size: 14).foregroundStyle(K.ok)
            case .failed: Icon(Icons.prStopped, size: 14).foregroundStyle(K.err)
            case .running: Spinner(size: 14)
            case .waiting: Circle().strokeBorder(K.label3, lineWidth: 1.5)
            case .asked: dot(K.warn)
            case .changesRequested: dot(K.err)
            case .approved: dot(K.ok)
            case .commented: Circle().strokeBorder(K.label2, lineWidth: 1.5).frame(width: z(9), height: z(9))
            }
        }
        .frame(width: z(14), height: z(14))
        .accessibilityHidden(true)
    }

    private func dot(_ color: Color) -> some View { Circle().fill(color).frame(width: z(9), height: z(9)) }

    init(_ outcome: HostingCheck.Outcome) {
        kind = switch outcome {
        case .passed: .passed
        case .failed: .failed
        case .running: .running
        case .waiting, .skipped: .waiting
        }
    }

    init(_ verdict: PullRequest.Reviewer.Verdict) {
        kind = switch verdict {
        case .requested: .asked
        case .approved: .approved
        case .changesRequested: .changesRequested
        case .commented: .commented
        }
    }
}

/// `.pchip`: a word about something: Open, Author, Outdated, Pending.
struct WordChip: View {
    enum Look { case plain, open, merged, closed, draft, attention }

    let text: String
    var look = Look.plain

    var body: some View {
        Text(text)
            .font(KFont.weighted(10.5, 0.35))
            .foregroundStyle(color)
            .padding(.horizontal, z(6))
            .frame(height: z(16))
            .background {
                let shape = RoundedRectangle(cornerRadius: z(5), style: .continuous)
                switch look {
                case .plain: shape.strokeBorder(K.sepStrong, lineWidth: 1)
                case .open: shape.fill(K.ok.opacity(0.14))
                case .merged: shape.fill(K.merged.opacity(0.14))
                case .closed: shape.fill(K.delBg)
                case .draft: shape.fill(K.chip2)
                case .attention: shape.fill(K.modBg)
                }
            }
            .fixedSize()
    }

    private var color: Color {
        switch look {
        case .plain, .draft: K.label2
        case .open: K.ok
        case .merged: K.merged
        case .closed: K.del
        case .attention: K.mod
        }
    }
}

/// `.rqck`: a checkbox's box.
struct CheckMark: View {
    let isOn: Bool
    var size: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: z(size * 0.28), style: .continuous)
        ZStack {
            if isOn {
                shape.fill(K.accent)
                Icon(Icons.check, size: size * 0.86).foregroundStyle(.white)
            } else {
                shape.fill(K.field)
                shape.strokeBorder(K.label3, lineWidth: 1.2)
            }
        }
        .frame(width: z(size), height: z(size))
        .accessibilityHidden(true)
    }
}

/// The line around something with round ends. (A stroked `Capsule` is drawn with a straight piece at each end.)
struct PillBorder: View {
    let height: CGFloat
    var color: Color = K.sepStrong

    var body: some View { RoundedRectangle(cornerRadius: z(height) / 2, style: .circular).strokeBorder(color, lineWidth: 1) }
}

/// `.bchip`: a branch's name, cut at its end when there's no room for all of it.
struct BranchChip: View {
    let name: String
    /// The branch the changes come from is gray, the one they go into is in the accent color.
    var isHead = false

    var body: some View {
        Text(name)
            .font(.system(size: z(11), weight: .semibold, design: .monospaced))
            .foregroundStyle(isHead ? K.label : K.accentText)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, z(7))
            .frame(height: z(20))
            .background(RoundedRectangle(cornerRadius: z(5), style: .continuous).fill(isHead ? K.chip2 : K.lt1))
            .help(name)
    }
}

/// `.lbl`: a label in GitHub's color for it, made readable on the panel.
struct LabelChip: View {
    let label: PullRequestDetails.Label
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = Self.color(label.color)
        Text(label.name)
            .font(.system(size: z(11.5), weight: .semibold))
            .foregroundStyle(Color(nsColor: Self.readable(color, onDark: scheme == .dark)))
            .lineLimit(1)
            .padding(.horizontal, z(8))
            .frame(height: z(20))
            .background(Capsule().fill(Color(nsColor: color).opacity(scheme == .dark ? 0.24 : 0.16)))
            .help(label.about ?? label.name)
    }

    static func color(_ hex: String) -> NSColor { K.hex(UInt32(hex, radix: 16) ?? 0x888888) }

    /// The same hue, dark enough on white or light enough on dark.
    static func readable(_ color: NSColor, onDark: Bool) -> NSColor {
        guard let rgb = color.usingColorSpace(.sRGB) else { return color }
        var color = (rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        func light(_ c: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
            func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
        }
        // Toward black or white until it stands out from the plate (4.5 : 1 against about 0.85 or 0.03).
        for _ in 0 ..< 24 {
            let isFine = onDark ? light(color) >= 0.31 : light(color) <= 0.15
            if isFine { break }
            color = onDark ? (color.0 + (1 - color.0) * 0.12, color.1 + (1 - color.1) * 0.12, color.2 + (1 - color.2) * 0.12)
                : (color.0 * 0.9, color.1 * 0.9, color.2 * 0.9)
        }
        return NSColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1)
    }
}

extension PullRequestDetails {
    /// "You", or a person's name.
    func title(of person: HostingPerson) -> String { person.login == viewer.login ? "You" : person.displayName }

    /// The same in the middle of a sentence.
    func name(of person: HostingPerson) -> String { person.login == viewer.login ? "you" : person.displayName }

    /// "you, Minji Park and a team".
    func names(of people: [HostingPerson], teams: Int = 0) -> String {
        let all = people.map(name(of:)) + (teams == 0 ? [] : teams == 1 ? ["a team"] : ["\(teams) teams"])
        guard let last = all.last else { return "someone" }
        return all.count == 1 ? last : all.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// How long ago something was; the exact time under the pointer.
struct WhenText: View {
    let date: Date
    let now: Date
    var before = ""

    var body: some View {
        Text(before + Formatters.shortRelative(date, now: now))
            .foregroundStyle(K.label2)
            .lineLimit(1)
            .help(date.formatted(date: .complete, time: .shortened))
    }
}

// MARK: - A text by someone

/// What someone wrote: GitHub's hidden ones fold, with why.
struct HostingCommentBody: View {
    let page: OpenPullRequest
    let comment: HostingComment
    /// Said when there are no words ("No description provided.").
    var none: String?
    @State private var showsHidden = false

    var body: some View {
        if let reason = comment.hiddenAs, !showsHidden {
            HStack(spacing: z(6)) {
                Text("Hidden on GitHub" + (reason == "hidden" ? "" : " as \(reason)"))
                    .foregroundStyle(K.label2)
                Button { showsHidden = true } label: { Text("Show").font(KFont.weighted(12.5, 0.35)).foregroundStyle(K.accentText) }
                    .buttonStyle(.plain)
            }
            .font(.system(size: z(12.5)))
        } else if let text = page.texts[comment.id], !text.pieces.isEmpty {
            RichTextView(text: text)
        } else if let none, comment.isEmpty {
            Text(none).italic().font(KFont.body).foregroundStyle(K.label2)
        }
    }
}

/// The reactions to something, each with how many people left it. A click adds yours to one, or takes it back.
struct ReactionPills: View {
    let page: OpenPullRequest
    let comment: HostingComment

    var body: some View {
        FlowLayout(spacing: z(5)) {
            ForEach(comment.reactions) { reaction in
                Button { page.react(reaction.kind, to: comment) } label: {
                    HStack(spacing: z(4)) {
                        Text(reaction.kind.emoji).font(.system(size: z(12)))
                        Text(reaction.count.formatted()).font(.system(size: z(11.5), weight: .semibold)).monospacedDigit()
                            .foregroundStyle(reaction.isYours ? K.accentText : K.label2)
                    }
                    .padding(.horizontal, z(7))
                    .frame(height: z(22))
                    .background(Capsule().fill(reaction.isYours ? K.accentSoft : .clear))
                    .overlay(PillBorder(height: 22, color: reaction.isYours ? K.accent.opacity(0.5) : K.sepStrong))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(people(reaction))
                .accessibilityLabel("\(reaction.kind.name), \(reaction.count)")
                .accessibilityAddTraits(reaction.isYours ? .isSelected : [])
            }
        }
        .allowsHitTesting(page.canSend && page.details?.canReact == true)
    }

    private func people(_ reaction: HostingReaction) -> String {
        var names = reaction.people.map(\.displayName)
        if reaction.count > names.count, !names.isEmpty { names.append("\(reaction.count - names.count) more") }
        return names.isEmpty ? Formatters.count(reaction.count, "person", "people") : names.joined(separator: ", ")
    }
}

// MARK: - A conversation on lines

/// `.thr`: the lines it's about, what was said, and whether it's resolved. In the conversation with its place and the end of
/// its code; under the lines in the changes without them.
struct PullRequestThreadView: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let thread: ReviewThread
    let now: Date
    var isInChanges = false
    @State private var showsAll = false

    /// How many comments show of a long one: half of them from its beginning, the others from its end.
    static let most = 50

    /// The comments that show, and how many between them don't. (One that waits to go out with your review always does.)
    private var shown: (first: [HostingComment], hidden: Int, last: [HostingComment]) {
        let all = thread.comments, part = Self.most / 2
        // (A few more aren't worth a click.)
        guard !showsAll, all.count >= Self.most + 5 else { return (all, 0, []) }
        let between = all[part ..< all.count - part], waiting = between.filter(\.isPending)
        return (Array(all.prefix(part)), between.count - waiting.count, waiting + all.suffix(part))
    }

    private var isFolded: Bool { thread.isResolved && !page.unfoldedThreads.contains(thread.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHead { head }
            if !isFolded {
                if !isInChanges || thread.isOutdated, let piece = thread.excerpt() {
                    line
                    excerpt(piece)
                }
                let (first, hidden, last) = shown
                ForEach(first) { comment in
                    if showsHead || comment.id != thread.comments.first?.id { line }
                    said(comment)
                }
                if hidden > 0 {
                    line
                    more(hidden)
                }
                ForEach(last) { comment in
                    line
                    said(comment)
                }
                if thread.commentCount > thread.comments.count {
                    line
                    Text("Loading \(Formatters.count(thread.commentCount - thread.comments.count, "more comment", "more comments"))…")
                        .font(.system(size: z(12)))
                        .foregroundStyle(K.label2)
                        .frame(maxWidth: .infinity)
                        .frame(height: z(30))
                }
                ThreadFooter(page: page, thread: thread)
            }
        }
        .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.content))
        .clipShape(RoundedRectangle(cornerRadius: z(8), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conversation on \(place)")
    }

    private var line: some View { K.sep.frame(height: 1) }

    // MARK: Where

    /// "31", or "27–31".
    private var lines: String {
        guard let last = thread.line ?? thread.originalLine else { return "" }
        let first = thread.line == nil ? thread.originalFirstLine : thread.firstLine
        return first.map { $0 < last ? "\($0)–\(last)" : "\(last)" } ?? "\(last)"
    }

    private var isRange: Bool { lines.contains("–") }
    private var name: String { (thread.path as NSString).lastPathComponent }
    private var place: String { thread.isOnFile || lines.isEmpty ? name : "\(name), \(isRange ? "lines" : "line") \(lines)" }
    private var showsHead: Bool { !isInChanges || thread.isResolved || isRange || thread.isOutdated }

    private var head: some View {
        HStack(spacing: z(8)) {
            if isInChanges {
                if thread.isOutdated {
                    title("\(isRange ? "Lines" : "Line") \(lines)" + (thread.originalCommit.map { " on \($0.prefix(7))" } ?? ""))
                } else if isRange {
                    title((thread.side == .old ? "Old lines " : "Lines ") + lines)
                }
            } else {
                let folder = (thread.path as NSString).deletingLastPathComponent
                Button { page.show(thread: thread) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: z(6)) {
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            if !folder.isEmpty { Text(folder + "/").foregroundStyle(K.label2).truncationMode(.middle).layoutPriority(-1) }
                            Text(name).fontWeight(.semibold).foregroundStyle(K.label).truncationMode(.middle)
                        }
                        .font(KFont.mono)
                        if !thread.isOnFile, !lines.isEmpty {
                            Text("\(isRange ? "lines" : "line") \(lines)").font(.system(size: z(12))).foregroundStyle(K.label2).fixedSize()
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, z(6))
                    .frame(height: z(22))
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverPlateStyle(radius: z(6)))
                .padding(.horizontal, -z(6))
                .help(thread.path + "\nShow in Changes")
            }
            if thread.isOnFile, !isInChanges { WordChip(text: "File") }
            if thread.isOutdated, !isInChanges {
                WordChip(text: "Outdated", look: .attention)
                    .help("The line changed after this comment." + (thread.originalCommit.map { " The code shown is from \($0.prefix(7))." } ?? ""))
            }
            if thread.isResolved {
                HStack(spacing: z(5)) {
                    Icon(Icons.check, size: 13).foregroundStyle(K.ok)
                    Text("Resolved" + (thread.resolvedBy.flatMap { by in page.details.map { " by " + $0.name(of: by) } } ?? ""))
                        .fontWeight(.semibold)
                        .foregroundStyle(K.label)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if thread.isResolved {
                Button {
                    if isFolded { page.unfoldedThreads.insert(thread.id) } else { page.unfoldedThreads.remove(thread.id) }
                } label: {
                    Text(isFolded ? "Show" : "Hide")
                        .font(KFont.weighted(12, 0.35))
                        .foregroundStyle(K.accentText)
                        .padding(.horizontal, z(6))
                        .frame(height: z(20))
                        .contentShape(Rectangle())
                }
                .buttonStyle(AccentPlateStyle())
                .accessibilityValue(isFolded ? "Folded" : "Shown")
            }
        }
        .font(.system(size: z(12)))
        .foregroundStyle(K.label2)
        .padding(.leading, z(12))
        .padding(.trailing, z(10))
        .frame(minHeight: z(34))
        .background(K.alt)
    }

    private func title(_ text: String) -> some View {
        Text(text).fontWeight(.semibold).foregroundStyle(K.label).lineLimit(1)
    }

    // MARK: What

    private func excerpt(_ piece: DiffHunk) -> some View {
        let hunk = ReviewHunk(id: "x:" + thread.id, hunk: piece, stage: .committed, path: thread.path)
        let syntax = (UserDefaults.kaern.object(forKey: SettingsKey.diffSyntax) as? Bool ?? true)
            ? SyntaxHighlighter.language(forPath: thread.path).map { HunkSyntax(piece.lines, in: $0) } : nil
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(piece.lines) { line in
                DiffRowView(item: .unified("\(line.id)", line, hunk, words: nil, syntax: syntax), repository: repository)
            }
        }
        .padding(.vertical, z(4))
    }

    private func said(_ comment: HostingComment) -> some View {
        HStack(alignment: .top, spacing: z(9)) {
            PersonAvatar(person: comment.author).padding(.top, z(1))
            VStack(alignment: .leading, spacing: z(2)) {
                HStack(spacing: z(6)) {
                    Text(comment.author.displayName).font(KFont.weighted(12, 0.35)).lineLimit(1)
                    if comment.isPending {
                        WordChip(text: "Pending", look: .attention)
                    } else {
                        WhenText(date: comment.created, now: now)
                    }
                    if comment.edited != nil { Text("· edited").font(.system(size: z(11.5))).foregroundStyle(K.label2) }
                    Spacer(minLength: 0)
                    CommentMenu(page: page, comment: comment, place: .thread, thread: thread)
                }
                .font(.system(size: z(12)))
                .frame(minHeight: z(20))
                if let written = page.edits[comment.id] {
                    EditBox(page: page, comment: comment, place: .thread, written: written).padding(.top, z(4))
                } else {
                    HostingCommentBody(page: page, comment: comment)
                }
                if !comment.reactions.isEmpty { ReactionPills(page: page, comment: comment).padding(.top, z(6)) }
            }
        }
        .padding(.horizontal, z(12))
        .padding(.vertical, z(10))
    }

    private func more(_ count: Int) -> some View {
        Button { showsAll = true } label: {
            Text("Show " + Formatters.count(count, "More Comment", "More Comments"))
                .font(.system(size: z(12), weight: .semibold))
                .foregroundStyle(K.accentText)
                .frame(maxWidth: .infinity)
                .frame(height: z(30))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
