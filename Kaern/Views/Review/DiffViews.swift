import KaernKit
import SwiftUI

// MARK: - Model

/// A hunk as Review shows it: from a commit, or from the working copy's staged (HEAD → index)
/// or unstaged (index → work tree) diff.
struct ReviewHunk: Identifiable, Equatable {
    enum Stage: Hashable { case committed, staged, unstaged }

    let id: String
    let hunk: DiffHunk
    let stage: Stage
    let path: String

    var header: String {
        hunk.section.isEmpty ? hunk.rangeDescription : hunk.rangeDescription + " " + hunk.section
    }
}

/// One file of the selection, with its hunks in file order.
struct ReviewFile: Identifiable, Equatable {
    let path: String
    var letter: String
    var additions = 0
    var deletions = 0
    var hunks: [ReviewHunk] = []
    /// Why there's nothing to show line by line ("Binary file", "Conflicted").
    var note: String?
    var stagedHunks = 0
    var unstagedHunks = 0
    /// Part of the working copy (hunks can be staged).
    var isWorking = false
    /// The working copy has unstaged changes in it (Stage File) — else Unstage File.
    var hasUnstaged = false
    /// The working copy has staged changes in it (the drawer's checkbox is on).
    var hasStaged = false
    /// Which of its diffs can have single lines staged, unstaged or discarded.
    var pickable: Set<ReviewHunk.Stage> = []
    /// A picture, an LFS file or a submodule: Review shows its own page (ScreenMarks).
    var special: SpecialFile?
    /// Where its two versions come from (pictures, LFS files, Quick Look).
    var sides = FileSides()
    /// Stored in Git LFS (its diff is of pointers).
    var isLFS = false

    var id: String { path }

    /// The changed lines that can be picked, in the order they show (for ⇧-click ranges).
    var pickOrder: [LinePick] {
        hunks.flatMap { hunk -> [LinePick] in
            guard pickable.contains(hunk.stage) else { return [] }
            return hunk.hunk.lines.filter(\.isChange).map { LinePick(stage: hunk.stage, hunk: hunk.hunk.id, line: $0.id) }
        }
    }
    var name: String { (path as NSString).lastPathComponent }

    /// "1 of 3 hunks staged" for a partially staged file.
    var partText: String? {
        guard isWorking, stagedHunks > 0, unstagedHunks > 0 else { return nil }
        return "\(stagedHunks) of \(stagedHunks + unstagedHunks) hunks staged"
    }
}

extension RepositoryModel {
    /// Matches the key `refreshDiffsIfNeeded` stores the compare diffs under.
    func compareKey(_ compare: CompareRange) -> String {
        "\(compare.base):\(compare.target ?? "worktree"):\(DiffPreferences.ignoresWhitespace):\(AppSettings.diffContext)"
    }

    /// The files Review and the Focus drawer show for the selection, in order. `nil` while the
    /// diffs are loading.
    ///
    /// Made once for what they're made from, not at every read: Review reads them on every pass,
    /// and each time they were new arrays SwiftUI compared file by file, hunk by hunk, with the last
    /// ones (a working copy of 800 files stopped the window for 1.7 s; one of 12,000 for good).
    /// Files that come out the same as before are the same arrays as before.
    var reviewFiles: [ReviewFile]? {
        // Read, so whoever asks hears when one of them changes (each change counts in `reviewInputs`).
        _ = (status, lineStats, workingMarks, workingDiffs, workingDiffsLoaded, commitDiffs?.id, compareDiffs?.key, selectedFiles,
             selection, review, commits.count)
        // The two settings a compare's diffs are loaded with: changed, the diffs on hand aren't the ones to show.
        let inputs = "\(reviewInputs):\(DiffPreferences.ignoresWhitespace):\(AppSettings.diffContext)"
        if let cached = reviewFilesCache, cached.inputs == inputs { return cached.files }
        var files = makeReviewFiles()
        if let cached = reviewFilesCache, cached.files == files { files = cached.files }
        reviewFilesCache = (inputs, files)
        return files
    }

    private func makeReviewFiles() -> [ReviewFile]? {
        if let compare = review?.compare {
            guard let loaded = compareDiffs, loaded.key == compareKey(compare) else { return nil }
            return loaded.diffs.map { ReviewFile(committed: $0, from: compare.base, to: compare.target) }
        }
        switch selection {
        case .workingCopy:
            guard workingDiffsLoaded else { return nil }
            return status.entries.map { entry in
                let diffs = workingDiffs[entry.path]
                var hunks: [(key: Int, order: Int, hunk: ReviewHunk)] = []
                for hunk in diffs?.staged?.hunks ?? [] {
                    // Staged hunks count lines in the index (their new side)…
                    hunks.append((hunk.newStart, 0, ReviewHunk(id: "s\(hunk.id)", hunk: hunk, stage: .staged, path: entry.path)))
                }
                for hunk in diffs?.unstaged?.hunks ?? [] {
                    // …and unstaged ones too (their old side), so they interleave in file order.
                    hunks.append((hunk.oldStart, 1, ReviewHunk(id: "u\(hunk.id)", hunk: hunk, stage: .unstaged, path: entry.path)))
                }
                hunks.sort { ($0.key, $0.order) < ($1.key, $1.order) }
                var file = ReviewFile(path: entry.path, letter: entry.submodule != nil ? "S" : entry.isUntracked ? "A" : entry.kind.letter)
                file.hunks = hunks.map(\.hunk)
                file.isWorking = true
                file.hasUnstaged = entry.hasUnstagedChanges
                file.hasStaged = entry.hasStagedChanges
                file.stagedHunks = diffs?.staged?.hunks.count ?? 0
                file.unstagedHunks = diffs?.unstaged?.hunks.count ?? 0
                if let staged = diffs?.staged, staged.supportsPartialPatches, !staged.stagesWholeFile { file.pickable.insert(.staged) }
                if let unstaged = diffs?.unstaged, unstaged.supportsPartialPatches, !unstaged.stagesWholeFile, !entry.isUntracked {
                    file.pickable.insert(.unstaged)
                }
                let staged = lineStats.staged[entry.path], unstaged = lineStats.unstaged[entry.path]
                file.additions = (staged?.additions ?? 0) + (unstaged?.additions ?? 0)
                file.deletions = (staged?.deletions ?? 0) + (unstaged?.deletions ?? 0)
                if entry.isConflicted {
                    file.note = "This file has conflicts. Resolve them in an editor, then stage it."
                } else if diffs?.staged?.isBinary == true || diffs?.unstaged?.isBinary == true {
                    file.note = "Binary file"
                } else if file.hunks.isEmpty {
                    file.note = entry.submodule != nil ? "Submodule changes" : "No line changes (mode or type only)"
                }
                let deleted = entry.worktreeStatus == "D" || (entry.indexStatus == "D" && entry.worktreeStatus == ".")
                file.sides = FileSides(old: entry.isUntracked || status.headID == nil || entry.indexStatus == "A" ? nil : .revision("HEAD"),
                                       new: deleted ? nil : .workTree)
                if let submodule = entry.submodule, !entry.isConflicted {
                    file.special = submodule.commitChanged
                        ? .submodule(SubmoduleSides(old: submodule.indexCommit, new: nil, stage: .unstaged,
                                                    changedInside: submodule.hasModifiedContent || submodule.hasUntrackedContent))
                        : submodule.headCommit != submodule.indexCommit
                            ? .submodule(SubmoduleSides(old: submodule.headCommit, new: submodule.indexCommit, stage: .staged))
                            : .submodule(SubmoduleSides(old: submodule.indexCommit, new: submodule.indexCommit, stage: .unstaged, changedInside: true))
                } else if !entry.isConflicted {
                    let diff = diffs?.unstaged ?? diffs?.staged
                    file.special = SpecialFile.detect(path: entry.path, diff: diff)
                    file.isLFS = diff?.lfsChange != nil || workingMarks.lfsSizes[entry.path] != nil
                }
                // A page of its own: no lines to pick.
                if file.special != nil { file.pickable = [] }
                return file
            }
        case .commit(let id):
            guard let loaded = commitDiffs, loaded.id == id else { return nil }
            let kinds = Dictionary(selectedFiles.map { ($0.path, $0.kind) }, uniquingKeysWith: { first, _ in first })
            let moves = Dictionary(selectedFiles.compactMap { file in file.submodule.map { (file.path, $0) } }, uniquingKeysWith: { first, _ in first })
            let parent = commit(id)?.parents.first
            return loaded.diffs.map { diff in
                let letter = kinds[diff.path]?.letter
                    ?? (diff.isNewFile ? "A" : diff.isDeletedFile ? "D" : diff.oldPath != nil ? "R" : "M")
                var file = ReviewFile(path: diff.path, letter: letter, additions: diff.additions, deletions: diff.deletions)
                file.hunks = diff.hunks.map { ReviewHunk(id: "c\($0.id)", hunk: $0, stage: .committed, path: diff.path) }
                if diff.isBinary { file.note = "Binary file" } else if diff.hunks.isEmpty { file.note = "No line changes (mode or type only)" }
                file.sides = FileSides(old: diff.isNewFile ? nil : parent.map { .revision($0) }, new: diff.isDeletedFile ? nil : .revision(id),
                                       oldPath: diff.oldPath)
                if let move = moves[diff.path] {
                    file.letter = "S"
                    file.special = .submodule(SubmoduleSides(old: move.old, new: move.new, stage: .committed(id)))
                } else {
                    file.special = SpecialFile.detect(path: diff.path, diff: diff)
                    file.isLFS = diff.lfsChange != nil
                }
                return file
            }
        }
    }
}

/// Changed character ranges of a line (Settings › Diff › Highlight the changed words).
typealias WordMarks = [Range<Int>]

/// One line of a rendered diff (flattened, so a long file scrolls lazily).
enum DiffRowItem: Identifiable {
    case header(ReviewHunk)
    case unified(String, DiffLine, ReviewHunk, words: ChangedWords?, syntax: HunkSyntax?)
    case split(String, left: DiffLine?, right: DiffLine?, hunk: ReviewHunk, words: ChangedWords?, syntax: HunkSyntax?)
    case note(String, String)
    case more(String, hidden: Int)

    var id: String {
        switch self {
        case .header(let hunk): "h:" + hunk.id
        case .unified(let id, _, _, _, _), .split(let id, _, _, _, _, _), .note(let id, _), .more(let id, _): id
        }
    }

    /// Rows of one file: at most `limit` rows of lines, and a "Show More" row for the rest.
    /// `words`: mark the changed words of edited lines. `syntax`: color the code by its language. (Each row carries where to
    /// ask for its own, `ChangedWords` and `HunkSyntax`: they're worked out when the row is drawn.)
    static func rows(for file: ReviewFile, layout: DiffLayout, limit: Int, words: Bool = false, syntax: Bool = false) -> [DiffRowItem] {
        if let note = file.note { return [.note(file.path + ":note", note)] }
        var rows: [DiffRowItem] = []
        var budget = limit
        var consumed = 0
        let total = file.hunks.reduce(0) { $0 + $1.hunk.lines.count }
        let language = syntax && file.special == nil ? SyntaxHighlighter.language(forPath: file.path) : nil
        hunks: for hunk in file.hunks {
            guard budget > 0 else { break }
            rows.append(.header(hunk))
            let prefix = hunk.id + ":"
            let changed = words ? ChangedWords(hunk.hunk.lines) : nil
            let code = language.map { HunkSyntax(hunk.hunk.lines, in: $0) }
            switch layout {
            case .unified:
                for line in hunk.hunk.lines {
                    guard budget > 0 else { break hunks }
                    rows.append(.unified(prefix + "\(line.id)", line, hunk, words: changed, syntax: code))
                    budget -= 1
                    consumed += 1
                }
            case .split:
                // Context on both sides; a run of deletions next to the additions that follow it.
                var deletions: [DiffLine] = []
                var additions: [DiffLine] = []
                var index = 0
                func flush() {
                    for row in 0..<max(deletions.count, additions.count) where budget > 0 {
                        let left = row < deletions.count ? deletions[row] : nil
                        let right = row < additions.count ? additions[row] : nil
                        rows.append(.split(prefix + "p\(index)", left: left, right: right, hunk: hunk, words: changed, syntax: code))
                        index += 1
                        budget -= 1
                        consumed += (left == nil ? 0 : 1) + (right == nil ? 0 : 1)
                    }
                    deletions.removeAll()
                    additions.removeAll()
                }
                for line in hunk.hunk.lines {
                    switch line.kind {
                    case .deletion: deletions.append(line)
                    case .addition: additions.append(line)
                    case .context:
                        flush()
                        guard budget > 0 else { break hunks }
                        rows.append(.split(prefix + "p\(index)", left: line, right: line, hunk: hunk, words: nil, syntax: code))
                        index += 1
                        budget -= 1
                        consumed += 1
                    case .noNewline:
                        // Split view leaves the marker out; it counts as shown.
                        consumed += 1
                    }
                }
                flush()
            }
        }
        let hidden = total - consumed
        if hidden > 0 { rows.append(.more(file.path + ":more", hidden: hidden)) }
        return rows
    }
}

/// The colored code of a hunk's lines, worked out when a row of the hunk is drawn, and then only as far down the
/// hunk as that row: the rows of a whole file are made to show the screenful that fits, and coloring all of them
/// first is what kept a big file from showing at once.
///
/// The old side (unchanged and deleted lines) and the new side (unchanged and added lines) are each read in order,
/// so a comment or string carries over lines removed or added on the other side. Unchanged lines take the new side's.
final class HunkSyntax {
    private let lines: [DiffLine]
    private let language: SyntaxLanguage
    /// The two sides, and where each line of the hunk is in the side it takes its colors from. Made at the first ask.
    private var sides: (old: SyntaxLines, new: SyntaxLines, places: [Int])?

    init(_ lines: [DiffLine], in language: SyntaxLanguage) {
        self.lines = lines
        self.language = language
    }

    /// The colored pieces of `line`, one of the hunk's.
    func spans(of line: DiffLine) -> [SyntaxSpan]? {
        guard line.kind != .noNewline, let index = index(of: line) else { return nil }
        if sides == nil { sides = makeSides() }
        let place = sides!.places[index]
        return line.kind == .deletion ? sides!.old.spans(at: place) : sides!.new.spans(at: place)
    }

    /// A line's id is its position in its hunk (`DiffLine.id`); looked up only if it ever isn't.
    private func index(of line: DiffLine) -> Int? {
        lines.indices.contains(line.id) && lines[line.id].id == line.id ? line.id : lines.firstIndex { $0.id == line.id }
    }

    private func makeSides() -> (old: SyntaxLines, new: SyntaxLines, places: [Int]) {
        var old: [String] = [], new: [String] = []
        var places = [Int](repeating: 0, count: lines.count)
        for (index, line) in lines.enumerated() {
            switch line.kind {
            case .context:
                places[index] = new.count
                old.append(line.text)
                new.append(line.text)
            case .addition:
                places[index] = new.count
                new.append(line.text)
            case .deletion:
                places[index] = old.count
                old.append(line.text)
            case .noNewline:
                break
            }
        }
        return (SyntaxLines(old, in: language), SyntaxLines(new, in: language), places)
    }
}

/// The rows of the files a diff view shows, kept while the file, the layout and the limits stay the same: the diff
/// of a file is cut into rows once, not on every pass of the view, and the changed words and the colors a row has asked
/// for (`ChangedWords`, `HunkSyntax`) stay with it.
final class DiffRowCache {
    private var entries: [String: (file: ReviewFile, layout: DiffLayout, limit: Int, words: Bool, syntax: Bool, rows: [DiffRowItem])] = [:]
    /// How many files' rows it keeps: all of them are dropped when one more comes.
    private var capacity: Int

    init(capacity: Int = 400) {
        self.capacity = capacity
    }

    /// The view shows this many files at once: all of them stay.
    func makeRoom(for files: Int) { capacity = max(capacity, files + 50) }

    func rows(for file: ReviewFile, layout: DiffLayout, limit: Int, words: Bool, syntax: Bool) -> [DiffRowItem] {
        if let entry = entries[file.path], entry.layout == layout, entry.limit == limit, entry.words == words, entry.syntax == syntax,
           entry.file == file {
            return entry.rows
        }
        let rows = DiffRowItem.rows(for: file, layout: layout, limit: limit, words: words, syntax: syntax)
        if entries[file.path] == nil, entries.count >= capacity { entries.removeAll() }
        entries[file.path] = (file, layout, limit, words, syntax, rows)
        return rows
    }
}

extension SyntaxKind {
    /// Its color in a diff (`K.syn…`).
    var color: Color {
        switch self {
        case .keyword, .constant: K.synKeyword
        case .string: K.synString
        case .comment: K.synComment
        case .number: K.synNumber
        case .type, .tag: K.synType
        case .function, .property: K.synFunction
        case .attribute, .variable: K.synAttribute
        case .preprocessor: K.synPreprocessor
        }
    }
}

// MARK: - Rows

/// Line picking in one working-copy file of Review: which lines can be picked and what a click does.
struct LinePicking {
    let file: ReviewFile
    let picks: LinePicks
    let pick: (LinePick) -> Void

    /// The pick for `line` of `hunk`, when it can be picked.
    func pick(for line: DiffLine?, in hunk: ReviewHunk) -> LinePick? {
        guard let line, line.isChange, file.pickable.contains(hunk.stage) else { return nil }
        return LinePick(stage: hunk.stage, hunk: hunk.hunk.id, line: line.id)
    }

    func isPicked(_ pick: LinePick?) -> Bool {
        guard let pick, picks.path == file.path else { return false }
        return picks.lines.contains(pick)
    }
}

/// Draws one diff row; hunk headers get Stage Hunk / Unstage Hunk on the working copy. With
/// `picking`, changed lines can be picked one by one (click, ⇧, ⌘).
///
/// In a stack, so that it's one view whatever the row is. A lazy list that can't tell how many views a row has makes the row
/// to find out, and on the way to a file further down it made every row before it: with hundreds of files that took seconds.
struct DiffRowView: View {
    let item: DiffRowItem
    let repository: RepositoryModel
    var picking: LinePicking?
    var onShowMore: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            DiffRowContent(item: item, repository: repository, picking: picking, onShowMore: onShowMore)
        }
    }
}

/// `DiffRowView` without the stack, for a row that has one already.
struct DiffRowContent: View {
    let item: DiffRowItem
    let repository: RepositoryModel
    var picking: LinePicking?
    var commenting: LineCommenting?
    var onShowMore: () -> Void = {}

    var body: some View {
        switch item {
        case .header(let hunk):
            HunkHeaderRow(hunk: hunk, repository: repository)
        case .unified(_, let line, let hunk, let words, let syntax):
            UnifiedLineRow(line: line, hunk: hunk, picking: picking, commenting: commenting, marks: words?.ranges(of: line), syntax: syntax?.spans(of: line))
        case .split(_, let left, let right, let hunk, let words, let syntax):
            SplitLineRow(left: left, right: right, hunk: hunk, picking: picking, commenting: commenting,
                         leftMarks: left.flatMap { words?.ranges(of: $0) }, rightMarks: right.flatMap { words?.ranges(of: $0) },
                         leftSyntax: left.flatMap { syntax?.spans(of: $0) }, rightSyntax: right.flatMap { syntax?.spans(of: $0) })
        case .note(_, let text):
            Text(text)
                .font(.system(size: z(12)))
                .foregroundStyle(K.label2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, z(16))
                .padding(.vertical, z(14))
        case .more(_, let hidden):
            Button(action: onShowMore) {
                Text("Show \(hidden.formatted()) More Lines")
                    .font(.system(size: z(12), weight: .semibold))
                    .foregroundStyle(K.accentText)
                    .frame(maxWidth: .infinity)
                    .frame(height: z(32))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// `.hh`: the hunk's range and section on the hunk color, with its staging button.
private struct HunkHeaderRow: View {
    let hunk: ReviewHunk
    let repository: RepositoryModel

    var body: some View {
        HStack(spacing: z(8)) {
            Text(hunk.header)
                .font(.system(size: z(11.5), design: .monospaced))
                .foregroundStyle(K.hunkText)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch hunk.stage {
            case .committed:
                EmptyView()
            case .unstaged:
                HunkButton(title: "Stage Hunk", isOn: false) {
                    repository.stageHunk(path: hunk.path, hunk: hunk.hunk.id)
                }
                .disabled(!repository.canChangeIndex)
            case .staged:
                HunkButton(title: "Unstage Hunk", isOn: true) {
                    repository.unstageHunk(path: hunk.path, hunk: hunk.hunk.id)
                }
                .disabled(!repository.canChangeIndex)
            }
        }
        .padding(.leading, z(16))
        .padding(.trailing, z(12))
        .frame(height: z(28))
        .background(K.hunk)
    }
}

/// `.hbtn`: Stage Hunk (outlined) or Unstage Hunk (filled, the hunk is staged). Not a `Button`: a diff of many
/// small hunks has one every few rows (`plainPress`).
private struct HunkButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Text(title)
            .font(.system(size: z(11.5), weight: .semibold))
            .foregroundStyle(isOn ? Color.white : K.accentText)
            .padding(.horizontal, z(9))
            .frame(height: z(22))
            .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(isOn ? K.accent : K.content))
            .overlay {
                if !isOn {
                    RoundedRectangle(cornerRadius: z(6), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 0.5)
                }
            }
            .plainPress(size: Self.size(of: title), action: action)
            .opacity(isEnabled ? 1 : 0.5)
            .fixedSize()
    }

    /// The label's size: its text in the label's font, and the room around it.
    private static func size(of title: String) -> CGSize {
        let key = "\(title) \(z(1))"
        if let size = sizes[key] { return size }
        let text = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: z(11.5), weight: .semibold)])
        let size = CGSize(width: text.size().width.rounded(.up) + z(9) * 2, height: z(22))
        sizes[key] = size
        return size
    }

    private static var sizes: [String: CGSize] = [:]
}

/// Line text as shown: tabs as four spaces, no carriage return.
nonisolated func displayText(_ text: String) -> String {
    var result = text
    if result.hasSuffix("\r") { result.removeLast() }
    if result.contains("\t") { result = result.replacingOccurrences(of: "\t", with: "    ") }
    return result
}

/// `.dl`: old number, new number, (✓ staged), marker, text. A picked line gets the accent
/// edge and tint (`.dl.lsel`).
///
/// A line row is its text over one drawing (`DiffRowDrawing`). As views (numbers, marks, gutters and fills in nested
/// stacks, some forty a row) making and measuring the rows was most of what scrolling a diff cost.
private struct UnifiedLineRow: View {
    let line: DiffLine
    let hunk: ReviewHunk
    let picking: LinePicking?
    var commenting: LineCommenting?
    var marks: WordMarks?
    var syntax: [SyntaxSpan]?
    @Environment(\.diffStyle) private var style

    var body: some View {
        let pick = picking?.pick(for: line, in: hunk)
        let picked = picking?.isPicked(pick) ?? commenting?.lights.left ?? false
        let metrics = DiffRowMetrics(split: false, marksColumn: picking != nil)
        DiffRowLayout(metrics: metrics) {
            DiffLineText(text: line.kind == .noNewline ? "No newline at end of file" : line.text, kind: line.kind,
                         marks: marks, syntax: line.kind == .noNewline ? nil : syntax, color: line.kind == .noNewline ? K.label2 : K.code)
            if let commenting, line.kind != .noNewline, let number = line.kind == .deletion ? line.oldNumber : line.newNumber {
                CommentArea(side: line.kind == .deletion ? .old : .new, line: number, plusX: z(82), commenting: commenting)
                    .layoutValue(key: DiffRowPartKey.self, value: .area(0))
            }
        }
        .font(style.font)
        .lineSpacing(style.lineSpacing)
        .background {
            DiffRowDrawing(metrics: metrics, font: style.font,
                           left: DiffRowDrawing.Side(kind: line.kind, old: line.oldNumber, new: line.newNumber, picked: picked,
                                                     staged: hunk.stage == .staged && line.isChange),
                           right: nil)
                .equatable()
        }
        .pickable(pick, picking: picking)
    }
}

/// A line's text: wrapped or on one line (Settings › Diff › Wrap long lines), with its code colored and
/// its changed words marked. On one line, the text scrolls sideways with the rest of the diff.
struct DiffLineText: View {
    let text: String
    let kind: DiffLine.Kind
    var marks: WordMarks?
    var syntax: [SyntaxSpan]?
    var color: Color = K.code
    @Environment(\.diffStyle) private var style
    @Environment(\.diffSideScroll) private var side

    var body: some View {
        if !style.wraps, let side {
            content
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side.noteLine(width: $0) }
                .offset(x: -side.offset)
                // Both bounds: the column's width, whatever the line's (the text goes under the clip).
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { side.noteColumn(width: $0) }
        } else if style.wraps {
            // The row's layout gives the text its column's width, and takes the height it wraps to.
            content
                .foregroundStyle(color)
        } else {
            content
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(text)
        }
    }

    private var content: Text {
        let shown = displayText(text)
        let words = kind == .addition || kind == .deletion ? marks ?? [] : []
        let code = syntax ?? []
        guard !words.isEmpty || !code.isEmpty else { return Text(shown) }
        var attributed = AttributedString(shown)
        let length = shown.count
        // Ranges count Characters of the raw text; tabs became four spaces.
        let offsets = Self.displayOffsets(text)
        func shownRange(_ range: Range<Int>) -> Range<AttributedString.Index>? {
            let lower = offsets[min(range.lowerBound, offsets.count - 1)]
            let upper = offsets[min(range.upperBound, offsets.count - 1)]
            guard lower < upper, upper <= length else { return nil }
            let start = attributed.index(attributed.startIndex, offsetByCharacters: lower)
            return start..<attributed.index(start, offsetByCharacters: upper - lower)
        }
        for span in code {
            if let range = shownRange(span.range) { attributed[range].foregroundColor = span.kind.color }
        }
        for mark in words {
            if let range = shownRange(mark) { attributed[range].backgroundColor = kind == .addition ? K.addWord : K.delWord }
        }
        return Text(attributed)
    }

    /// Where each raw character starts in the shown text (one past the end last).
    private static func displayOffsets(_ text: String) -> [Int] {
        var offsets: [Int] = []
        var position = 0
        for character in text {
            offsets.append(position)
            if character == "\t" { position += 4 } else if character == "\r" { continue } else { position += 1 }
        }
        offsets.append(position)
        return offsets
    }
}

/// `.srow`: the old side and the new side; a missing side is striped. Each changed side can
/// be picked on its own.
private struct SplitLineRow: View {
    let left: DiffLine?
    let right: DiffLine?
    let hunk: ReviewHunk
    let picking: LinePicking?
    var commenting: LineCommenting?
    var leftMarks: WordMarks?
    var rightMarks: WordMarks?
    var leftSyntax: [SyntaxSpan]?
    var rightSyntax: [SyntaxSpan]?
    @Environment(\.diffStyle) private var style

    var body: some View {
        let metrics = DiffRowMetrics(split: true, marksColumn: picking != nil)
        // A side is changed (its colors, its ✓, a click picks it) when it's the deleted or the added line.
        let leftChanged = left?.kind == .deletion, rightChanged = right?.kind == .addition
        let leftPick = leftChanged ? picking?.pick(for: left, in: hunk) : nil
        let rightPick = rightChanged ? picking?.pick(for: right, in: hunk) : nil
        DiffRowLayout(metrics: metrics) {
            if let left {
                DiffLineText(text: left.text, kind: leftChanged ? left.kind : .context, marks: leftChanged ? leftMarks : nil, syntax: leftSyntax)
                    .layoutValue(key: DiffRowPartKey.self, value: .text(0))
            }
            if let right {
                DiffLineText(text: right.text, kind: rightChanged ? right.kind : .context, marks: rightChanged ? rightMarks : nil, syntax: rightSyntax)
                    .layoutValue(key: DiffRowPartKey.self, value: .text(1))
            }
            if let leftPick, let picking {
                PickArea(pick: leftPick, picking: picking).layoutValue(key: DiffRowPartKey.self, value: .area(0))
            }
            if let rightPick, let picking {
                PickArea(pick: rightPick, picking: picking).layoutValue(key: DiffRowPartKey.self, value: .area(1))
            }
            // An unchanged line is the same on both sides: a comment on it goes to the new one.
            if let commenting, leftChanged, let number = left?.oldNumber {
                CommentArea(side: .old, line: number, plusX: z(34), commenting: commenting).layoutValue(key: DiffRowPartKey.self, value: .area(0))
            }
            if let commenting, let number = right?.newNumber {
                CommentArea(side: .new, line: number, plusX: z(34), commenting: commenting).layoutValue(key: DiffRowPartKey.self, value: .area(1))
            }
        }
        .font(style.font)
        .lineSpacing(style.lineSpacing)
        .background {
            DiffRowDrawing(metrics: metrics, font: style.font,
                           left: left.map { DiffRowDrawing.Side(kind: leftChanged ? $0.kind : .context, old: $0.oldNumber, new: nil,
                                                                picked: picking?.isPicked(leftPick) ?? commenting?.lights.left ?? false,
                                                                staged: leftChanged && hunk.stage == .staged) },
                           right: right.map { DiffRowDrawing.Side(kind: rightChanged ? $0.kind : .context, old: $0.newNumber, new: nil,
                                                                  picked: picking?.isPicked(rightPick) ?? commenting?.lights.right ?? false,
                                                                  staged: rightChanged && hunk.stage == .staged) })
                .equatable()
        }
    }
}

/// Where the pieces of a line row are: the design's sizes, at the zoom.
nonisolated private struct DiffRowMetrics: Equatable {
    /// The old side and the new side next to each other (`false`: one line with both numbers).
    let split: Bool
    /// The row has the column of ✓ marks: a working-copy file whose lines can be picked.
    let marksColumn: Bool
    let numberWidth: CGFloat
    let numberTrailing: CGFloat
    let markWidth: CGFloat
    /// Unified: the "+" or "−" before the text.
    let markerWidth: CGFloat
    let textLeading: CGFloat
    let textTrailing: CGFloat
    let minHeight: CGFloat
    /// The accent edge of a picked line.
    let pickedEdge: CGFloat

    init(split: Bool, marksColumn: Bool) {
        self.split = split
        self.marksColumn = marksColumn
        numberWidth = z(split ? 35 : 36)
        numberTrailing = z(split ? 9 : 10)
        markWidth = marksColumn ? z(14) : 0
        markerWidth = split ? 0 : z(18)
        textLeading = split ? (marksColumn ? z(2) : z(8)) : 0
        textTrailing = z(split ? 12 : 16)
        minHeight = z(20)
        pickedEdge = z(3)
    }

    /// A split side has its own number, a unified line the old and the new one.
    var numbers: Int { split ? 1 : 2 }
    var numberCell: CGFloat { numberWidth + numberTrailing }
    var textStart: CGFloat { CGFloat(numbers) * numberCell + markWidth + markerWidth + textLeading }

    /// A split row's sides share what the line between them leaves, half each, and each piece goes to the whole pixel
    /// nearest to where that puts it, as the views did. On a width that leaves half a pixel over, the drawing gives
    /// that pixel to the old side in every row, so the line between the sides is straight. (As a stack of two views,
    /// the side whose text could stretch less took it: the line stepped a pixel left and right from row to row.)
    func sideWidth(in width: CGFloat) -> CGFloat { split ? (width - 1) / 2 : width }
    func sideX(_ side: Int, in width: CGFloat) -> CGFloat { side == 0 ? 0 : sideWidth(in: width) + 1 }
    /// The room a side's text has.
    func column(in width: CGFloat) -> CGFloat { max(0, sideWidth(in: width) - textStart - textTrailing) }
}

/// What a view in a line row is: a side's text, or the area of a side that a click picks.
nonisolated private enum DiffRowPart: Equatable {
    case text(Int)
    case area(Int)
}

nonisolated private struct DiffRowPartKey: LayoutValueKey {
    static let defaultValue = DiffRowPart.text(0)
}

/// Puts a line row's texts in their columns, from the top, and makes the row as tall as the taller one (20 pt of the
/// design at least). The texts are measured once each, at their column's width.
private struct DiffRowLayout: Layout {
    let metrics: DiffRowMetrics

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // A list gives the row its width; asked for its own, the row is as wide as its texts need.
        let width = proposal.width ?? ownWidth(subviews)
        let column = ProposedViewSize(width: metrics.column(in: width), height: nil)
        var height = metrics.minHeight
        for subview in subviews {
            if case .text = subview[DiffRowPartKey.self] { height = max(height, subview.sizeThatFits(column).height) }
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = ProposedViewSize(width: metrics.column(in: bounds.width), height: nil)
        for subview in subviews {
            switch subview[DiffRowPartKey.self] {
            case .text(let side):
                subview.place(at: CGPoint(x: bounds.minX + metrics.sideX(side, in: bounds.width) + metrics.textStart, y: bounds.minY),
                              anchor: .topLeading, proposal: column)
            case .area(let side):
                subview.place(at: CGPoint(x: bounds.minX + metrics.sideX(side, in: bounds.width), y: bounds.minY), anchor: .topLeading,
                              proposal: ProposedViewSize(width: metrics.sideWidth(in: bounds.width), height: bounds.height))
            }
        }
    }

    private func ownWidth(_ subviews: Subviews) -> CGFloat {
        var widest: CGFloat = 0
        for subview in subviews {
            if case .text = subview[DiffRowPartKey.self] { widest = max(widest, subview.sizeThatFits(.unspecified).width) }
        }
        let side = metrics.textStart + widest + metrics.textTrailing
        return metrics.split ? side * 2 + 1 : side
    }
}

/// The side of a split row that a click picks (the caller reads ⇧ and ⌘).
private struct PickArea: View {
    let pick: LinePick
    let picking: LinePicking

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { picking.pick(pick) }
            .pointerStyle(.link)
    }
}

/// Commenting on lines (a pull request's changes): a "+" on the line under the pointer.
struct LineCommenting {
    /// This row is one of those a comment is being written about. (A unified row has only a left side.)
    var lights: (left: Bool, right: Bool)
    /// The "+" of this side shows without a pointer (the debug driver's: test windows get none).
    var shownPlus: (side: ReviewThread.Side, line: Int)?
    /// A click on the "+" of a line, or a ⇧-click.
    let begin: (ReviewThread.Side, Int, Bool) -> Void
}

/// `.lplus`: a side of a line row that shows a "+" while the pointer is over it.
private struct CommentArea: View {
    let side: ReviewThread.Side
    let line: Int
    let plusX: CGFloat
    let commenting: LineCommenting
    @State private var isUnderPointer = false

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onHover { isUnderPointer = $0 }
            .overlay(alignment: .topLeading) {
                if isUnderPointer || commenting.shownPlus.map({ $0 == (side, line) }) == true {
                    Icon(Icons.plus, size: 12)
                        .foregroundStyle(.white)
                        .frame(width: z(20), height: z(20))
                        .background(RoundedRectangle(cornerRadius: z(5), style: .continuous).fill(K.accent).shadow(color: .black.opacity(0.2), radius: 1.5, y: 1))
                        .plainPress(size: CGSize(width: z(20), height: z(20))) { commenting.begin(side, line, KaernWindow.clickModifiers.contains(.shift)) }
                        .help("Comment on " + title + "\n⇧-click for several lines")
                        .debugFrame("plus")
                        .offset(x: plusX)
                        .transition(.opacity)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Comment on " + title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { commenting.begin(side, line, false) }
    }

    private var title: String { (side == .old ? "old line " : "line ") + "\(line)" }
}

/// What a line row shows besides its text, in one drawing: the fill of each side, its gutter with the line number,
/// the ✓ of a staged line, a unified line's "+" or "−", the stripes of a side that has no line, the accent edge and
/// tint of a picked line, and the line between the two sides. Every piece is where the views it replaced were, to
/// the pixel (compared row by row when it was written: in each state, at several widths, light and dark).
private struct DiffRowDrawing: View, Equatable {
    struct Side: Equatable {
        /// Decides the colors: a split side that isn't the changed one is drawn as an unchanged line.
        var kind: DiffLine.Kind
        /// A split side's own number, or a unified line's old one.
        var old: Int?
        /// A unified line's new number.
        var new: Int?
        var picked: Bool
        /// Shows the ✓.
        var staged: Bool
    }

    let metrics: DiffRowMetrics
    let font: Font
    let left: Side?
    /// The new side of a split row.
    let right: Side?

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .accessibilityElement()
        .accessibilityLabel(spoken)
    }

    /// The numbers and the ✓, which were texts of their own: "Old line 14, new line 14, staged".
    private var spoken: String {
        var parts: [String] = []
        if let number = left?.old { parts.append("Old line \(number)") }
        if let number = metrics.split ? right?.old : left?.new { parts.append("New line \(number)") }
        if left?.staged == true || right?.staged == true { parts.append("staged") }
        return parts.joined(separator: ", ")
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        // Views are placed on whole pixels: so is every piece here.
        let scale = context.environment.displayScale
        func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let sideWidth = metrics.sideWidth(in: size.width)
        for (index, side) in [left, right].enumerated() where index == 0 || metrics.split {
            let origin = metrics.sideX(index, in: size.width)
            let minX = snapped(origin), maxX = snapped(origin + sideWidth)
            let rect = CGRect(x: minX, y: 0, width: maxX - minX, height: size.height)
            guard let side else {
                stripes(in: &context, rect)
                continue
            }
            let colors = DiffColors(kind: side.kind)
            let isColored = side.picked || side.kind == .addition || side.kind == .deletion
            if isColored { context.fill(Path(rect), with: .color(side.picked ? K.accentSoft : colors.line)) }
            var x = origin
            for number in metrics.split ? [side.old] : [side.old, side.new] {
                if isColored {
                    let cell = CGRect(x: snapped(x), y: 0, width: snapped(x + metrics.numberCell) - snapped(x), height: size.height)
                    context.fill(Path(cell), with: .color(side.picked ? K.accentSoft : colors.gutter))
                }
                if let number {
                    let text = context.resolve(Text(String(number)).font(font).fontWeight(side.picked ? .bold : .regular)
                        .foregroundStyle(side.picked ? K.accentText : K.label2))
                    let width = text.measure(in: CGSize(width: CGFloat.infinity, height: .infinity)).width
                    if width <= metrics.numberWidth {
                        context.draw(text, at: CGPoint(x: snapped(x + metrics.numberWidth - width), y: 0), anchor: .topLeading)
                    } else {
                        // A number wider than its column (line 10,000 on, or a big font) is drawn narrower, clear of
                        // a picked line's edge. As a view it wrapped, and its row was two lines tall.
                        var narrow = context
                        narrow.translateBy(x: snapped(x + metrics.numberWidth), y: 0)
                        narrow.scaleBy(x: (metrics.numberWidth - metrics.pickedEdge - 1) / width, y: 1)
                        narrow.draw(text, at: .zero, anchor: .topTrailing)
                    }
                }
                x += metrics.numberCell
            }
            if metrics.marksColumn {
                if side.staged {
                    centered(Text("✓").font(.system(size: z(10), weight: .heavy)).foregroundStyle(K.add), in: &context,
                             from: x, width: metrics.markWidth, snapped: snapped)
                }
                x += metrics.markWidth
            }
            if !metrics.split, side.kind == .addition || side.kind == .deletion {
                centered(Text(side.kind == .addition ? "+" : "−").font(font).foregroundStyle(side.kind == .addition ? K.add : K.del),
                         in: &context, from: x, width: metrics.markerWidth, snapped: snapped)
            }
            if side.picked {
                context.fill(Path(CGRect(x: minX, y: 0, width: snapped(origin + metrics.pickedEdge) - minX, height: size.height)), with: .color(K.accent))
            }
        }
        if metrics.split {
            let x = snapped(sideWidth)
            context.fill(Path(CGRect(x: x, y: 0, width: snapped(sideWidth + 1) - x, height: size.height)), with: .color(K.sep))
        }
    }

    /// A short text in the middle of its column, at the top.
    private func centered(_ text: Text, in context: inout GraphicsContext, from x: CGFloat, width: CGFloat, snapped: (CGFloat) -> CGFloat) {
        let resolved = context.resolve(text)
        let size = resolved.measure(in: CGSize(width: CGFloat.infinity, height: .infinity))
        context.draw(resolved, at: CGPoint(x: snapped(x + (width - size.width) / 2), y: 0), anchor: .topLeading)
    }

    /// The side without a line: 5 pt diagonal stripes every 10 pt (`.sd.empty`).
    private func stripes(in context: inout GraphicsContext, _ rect: CGRect) {
        context.drawLayer { layer in
            layer.clip(to: Path(rect))
            layer.translateBy(x: rect.minX, y: rect.minY)
            let step: CGFloat = z(10) * 2.0.squareRoot()
            var offset: CGFloat = -rect.height
            var path = Path()
            while offset < rect.width + rect.height {
                path.move(to: CGPoint(x: offset, y: rect.height))
                path.addLine(to: CGPoint(x: offset + rect.height, y: 0))
                offset += step
            }
            layer.stroke(path, with: .color(K.emptyA), lineWidth: 5)
        }
    }
}

private extension View {
    /// Clicking picks the line (the caller reads ⇧ and ⌘).
    @ViewBuilder
    func pickable(_ pick: LinePick?, picking: LinePicking?) -> some View {
        if let pick, let picking {
            contentShape(Rectangle())
                .onTapGesture { picking.pick(pick) }
                .pointerStyle(.link)
        } else {
            self
        }
    }
}

/// Line and gutter colors of a diff line.
struct DiffColors {
    let line: Color
    let gutter: Color

    init(kind: DiffLine.Kind) {
        switch kind {
        case .addition:
            line = K.addBg
            gutter = K.addGut
        case .deletion:
            line = K.delBg
            gutter = K.delGut
        case .context, .noNewline:
            line = .clear
            gutter = .clear
        }
    }
}

/// The empty side of a split row: 5 pt diagonal stripes every 10 pt (`.sd.empty`).
struct StripeFill: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = z(10) * 2.0.squareRoot()
            var offset: CGFloat = -size.height
            var path = Path()
            while offset < size.width + size.height {
                path.move(to: CGPoint(x: offset, y: size.height))
                path.addLine(to: CGPoint(x: offset + size.height, y: 0))
                offset += step
            }
            context.stroke(path, with: .color(K.emptyA), lineWidth: 5)
        }
        .clipped()
    }
}

// MARK: - Shared bits

/// The status letter tile (`.st`): M, A, D… on its color.
struct StatusTile: View {
    let letter: String
    var selected = false

    var body: some View {
        Text(letter)
            .font(.system(size: z(10), weight: .bold))
            .foregroundStyle(selected ? .white : foreground)
            .frame(width: z(16), height: z(16))
            .background(RoundedRectangle(cornerRadius: z(4), style: .continuous).fill(selected ? Color.white.opacity(0.22) : fill))
    }

    private var foreground: Color {
        switch letter {
        case "A", "U", "?": K.add
        case "D": K.del
        case "!": K.err
        case "S": K.sub
        default: K.mod
        }
    }

    private var fill: Color {
        switch letter {
        case "A", "U", "?": K.addBg
        case "D": K.delBg
        case "!": K.delBg
        case "S": K.subBg
        default: K.modBg
        }
    }
}

/// `+12 −3` in the monospaced stat style.
struct LineCounts: View {
    let additions: Int?
    let deletions: Int?
    var selected = false

    var body: some View {
        HStack(spacing: z(5)) {
            if let additions, additions > 0 { Text("+\(additions)").foregroundStyle(selected ? .white.opacity(0.85) : K.add) }
            if let deletions, deletions > 0 { Text("−\(deletions)").foregroundStyle(selected ? .white.opacity(0.85) : K.del) }
        }
        .font(.system(size: z(11), design: .monospaced))
        .fixedSize()
    }
}

/// The folder in secondary text, then the file name (`.fpath`).
struct FilePathText: View {
    let path: String
    var showsDirectory = true
    var nameWeight: Font.Weight = .regular
    var selected = false
    var size: CGFloat = 12.5

    var body: some View {
        let directory = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        // About the width of a letter and "…".
        FolderThenName(leastFolder: z(size) * 1.7) {
            if showsDirectory, !directory.isEmpty {
                Text(directory + "/")
                    .foregroundStyle(selected ? .white.opacity(0.85) : K.label2)
                    .truncationMode(.tail)
            }
            Text(name)
                .fontWeight(nameWeight)
                .foregroundStyle(selected ? .white : K.label)
        }
        .font(.system(size: z(size)))
        .lineLimit(1)
    }
}

/// The name as wide as it needs (cut short only when even it doesn't fit), the folder in what's
/// left before it. Less room than `leastFolder`, and the folder doesn't show: a narrow panel would
/// show a sliver of its first letter.
private struct FolderThenName: Layout {
    let leastFolder: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = widths(in: proposal.width, subviews)
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: widths.reduce(0, +), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(in: bounds.width, subviews)) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }

    /// Each part's width: the folder (when there is one), then the name.
    private func widths(in available: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        guard let available, let nameIdeal = ideal.last else { return ideal }
        let name = min(nameIdeal, available)
        guard ideal.count > 1 else { return [name] }
        let room = available - name
        guard room >= leastFolder else { return [0, name] }
        // Cut short, the folder ("scri…") is narrower than the room: the name follows right after it.
        let folder = ideal[0] <= room ? ideal[0] : subviews[0].sizeThatFits(ProposedViewSize(width: room, height: nil)).width
        return [min(folder, room), name]
    }
}

// MARK: - Diff settings

/// How diffs are drawn (Settings › Diff): font and wrapping. (Changed-word marks are part of the
/// rows a view makes, so each view reads that setting itself.)
struct DiffStyle {
    var font: Font = .system(size: z(12), design: .monospaced)
    var lineSpacing: CGFloat = z(4)
    var wraps = true
}

extension EnvironmentValues {
    @Entry var diffStyle = DiffStyle()
}

/// Reads the diff settings and hands them to the rows below.
struct DiffSettingsReader: ViewModifier {
    @AppStorage(SettingsKey.diffWrap, store: .kaern) private var wraps = true
    @AppStorage(SettingsKey.diffFontName, store: .kaern) private var fontName = ""
    @AppStorage(SettingsKey.diffFontSize, store: .kaern) private var fontSize = 12.0

    func body(content: Content) -> some View {
        _ = (fontName, fontSize)
        // The font the settings name, at the zoom; rows are 20 pt of the design tall.
        let chosen = AppSettings.diffFont
        let font = NSFont(descriptor: chosen.fontDescriptor, size: z(chosen.pointSize)) ?? chosen
        return content.environment(\.diffStyle, DiffStyle(font: Font(font), lineSpacing: z(max(2, 20 - chosen.pointSize * 1.33)), wraps: wraps))
    }
}

extension View {
    func diffSettings() -> some View { modifier(DiffSettingsReader()) }
}
