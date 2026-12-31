import KaernKit
import SwiftUI

/// What the changes need in the page's bar: file by file, all commits or one, side by side or in one column.
struct PullRequestChangesControls: View {
    let page: OpenPullRequest
    let showsStep: Bool
    let showsScope: Bool
    @AppStorage(DiffPreferences.layoutKey, store: .kaern) private var layout = DiffLayout.split

    var body: some View {
        let files = page.files
        let index = files.firstIndex { $0.path == page.currentFile } ?? 0
        if showsStep, !files.isEmpty {
            HStack(spacing: z(2)) {
                StepButton(icon: Icons.arrowLeft, label: "Previous file") { page.stepFile(-1) }.disabled(index <= 0)
                Text("\(index + 1) of \(files.count)")
                    .font(.system(size: z(11.5)))
                    .monospacedDigit()
                    .foregroundStyle(K.label2)
                    .frame(minWidth: z(44))
                    .fixedSize()
                StepButton(icon: Icons.arrowRight, label: "Next file") { page.stepFile(1) }.disabled(index >= files.count - 1)
            }
        }
        if showsScope { scope }
        SegmentedChoice(options: [(DiffLayout.split, "Split"), (.unified, "Unified")], selection: $layout, label: "Diff layout")
    }

    /// All of it, or one commit's part.
    private var scope: some View {
        let commits = page.details?.commits ?? []
        return Menu {
            Toggle("All Changes", isOn: Binding(get: { page.commit == nil }, set: { _ in page.show(commit: nil) }))
            Divider()
            ForEach(commits) { commit in
                Toggle("\(commit.id.prefix(7))  \(commit.summary)", isOn: Binding(get: { page.commit == commit.id }, set: { _ in page.show(commit: commit.id) }))
            }
        } label: {
            HStack(spacing: z(5)) {
                Text(page.commit.map { "Commit \($0.prefix(7))" } ?? "All Changes")
                Icon(Icons.chevronDown, size: 9).foregroundStyle(K.label2)
            }
            .font(.system(size: z(11.5), weight: .semibold))
            .foregroundStyle(K.label)
            .padding(.horizontal, z(9))
            .frame(height: z(24))
            .controlSurface(radius: z(7))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(commits.isEmpty)
        .help(Formatters.count(commits.count, "commit", "commits"))
    }
}

/// The changes of a pull request: every file's diff one under another, with the conversations under their lines.
struct PullRequestChangesView: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    /// Opens the review's popover, in the panel.
    let review: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let id = page.commit { strip(id) }
            switch page.changesStage {
            case .ready:
                if let files = page.changes?.files, !files.isEmpty {
                    // Another pull request, commit or visit: from the top, with nothing remembered.
                    ChangesList(repository: repository, page: page, files: files, review: review).id("\(page.number) \(page.visit) \(page.commit ?? "")")
                } else {
                    nothing
                }
            case .none: ChangesSkeleton(text: "Loading the changes…")
            case .loading(let what): ChangesSkeleton(text: what)
            case .failed(let why): failure(why)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(K.content)
        .diffSettings()
    }

    /// One commit's part shows: which, and the way back to all of it.
    private func strip(_ id: String) -> some View {
        HStack(spacing: z(8)) {
            Text(id.prefix(7)).font(KFont.hash).foregroundStyle(K.label2)
            Text(page.details?.commits.first { $0.id == id }?.summary ?? "").font(.system(size: z(12.5), weight: .semibold)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            GhostButton(title: "Show All Changes") { page.show(commit: nil) }
        }
        .padding(.leading, z(16))
        .padding(.trailing, z(12))
        .frame(height: z(36))
        .background(K.alt)
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
    }

    private var nothing: some View {
        instead {
            Text(page.commit == nil ? "This pull request changes no files" : "This commit changes no files")
                .font(.system(size: z(13), weight: .semibold))
                .foregroundStyle(K.label2)
        }
    }

    /// What stands there instead of the changes. Comments on them that weren't sent are under it: their texts can still be had.
    private func instead(isLost: Bool = true, @ViewBuilder _ what: () -> some View) -> some View {
        let written = page.commit == nil ? page.lineDrafts.map(\.id).filter { page.lineTexts[$0]?.isBlank == false } : []
        let what = what()
        return GeometryReader { room in
            ScrollView {
                VStack(spacing: z(28)) {
                    what
                    if !written.isEmpty { StrayDrafts(page: page, ids: written, isLost: isLost) }
                }
                .padding(z(40))
                .frame(maxWidth: .infinity, minHeight: room.size.height)
            }
        }
    }

    private func failure(_ why: String) -> some View {
        instead(isLost: false) { reason(why) }
    }

    private func reason(_ why: String) -> some View {
        VStack(spacing: z(8)) {
            Text("The changes couldn’t be loaded").font(.system(size: z(15), weight: .bold))
            Text(why)
                .font(.system(size: z(13)))
                .lineSpacing(z(2))
                .foregroundStyle(K.label2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: z(460))
                .textSelection(.enabled)
            HStack(spacing: z(8)) {
                SheetActionButton(title: "Try Again", primary: true) {
                    page.changesStage = .none
                    page.loadChanges()
                }
                SheetActionButton(title: "Open on GitHub") { page.pulls?.openPage(page.pull?.page.appending(path: "files")) }
            }
            .padding(.top, z(8))
        }
    }
}

/// The files, one under another.
private struct ChangesList: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let files: [ReviewFile]
    let review: () -> Void
    @AppStorage(DiffPreferences.layoutKey, store: .kaern) private var layout = DiffLayout.split
    @AppStorage(SettingsKey.diffWords, store: .kaern) private var words = true
    @AppStorage(SettingsKey.diffSyntax, store: .kaern) private var syntax = true
    @State private var limits: [String: Int] = [:]
    /// How many files have rows: the first ones, and more as the end comes near (`ReviewView.fileLimit`).
    @State private var fileLimit = ChangesList.firstFiles
    @State private var rowCache = DiffRowCache()
    /// Which files' headers are at the top or over it, of the ones that are there.
    @State private var tops = HeaderTops()

    private static let lineLimit = 2_000
    private static let firstFiles = 40

    // MARK: The files

    var body: some View {
        let known = Dictionary(page.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        rowCache.makeRoom(for: files.count)
        return ScrollViewReader { proxy in
            ScrollView {
                TimelineView(.everyMinute) { _ in
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(files.prefix(fileLimit)) { file in
                            let shown = known[file.path] ?? OpenPullRequest.File(path: file.path, letter: file.letter, additions: file.additions, deletions: file.deletions)
                            let isFolded = page.isFolded(shown)
                            Section {
                                ForEach(isFolded ? [] : rows(of: file)) { row in
                                    ChangesRowView(row: row, repository: repository, page: page, now: .now) { limits[file.path] = Int.max }
                                }
                            } header: {
                                ChangesFileHeader(page: page, file: shown, isFolded: isFolded)
                                    .contextTarget(.pullRequestFile(path: file.path, number: page.number), ring: ContextRing(radius: 0, inset: 1))
                                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY <= 40 } action: { isAbove in
                                        tops.isAbove[file.path] = isAbove
                                        follow()
                                    }
                                    // Far from what shows it isn't there to say where it is. (The one at the top always is.)
                                    .onDisappear { tops.isAbove[file.path] = nil }
                            }
                        }
                        if files.count > fileLimit {
                            Color.clear.frame(height: 1).onAppear { fileLimit += Self.firstFiles }.id(fileLimit)
                        } else {
                            end
                        }
                    }
                }
            }
            .contextClip()
            .diffSideScrolling(resetKey: "\(page.changes?.key ?? "") \(layout)")
            .onScrollGeometryChange(for: ScrollPlace.self) { ScrollPlace($0) } action: { old, new in
                tops.isAtEnd = new.isAtEnd
                // Moved, and not by a click in the list that's still being carried out.
                if abs(new.offset - old.offset) > 0.5, Date.now >= tops.quietUntil { tops.isHeld = false }
                follow()
            }
            .onChange(of: page.fileRequest, initial: true) { _, request in if let request { go(to: request, proxy) } }
            .onChange(of: openBox) { _, box in if let box { show(box, proxy) } }
        }
    }

    /// Where the changes are scrolled to.
    nonisolated private struct ScrollPlace: Equatable {
        let offset: CGFloat
        let isAtEnd: Bool

        init(_ geometry: ScrollGeometry) {
            offset = geometry.contentOffset.y
            isAtEnd = offset > 0 && offset + geometry.containerSize.height >= geometry.contentSize.height - 2
        }
    }

    /// The file at the top is the one the list marks, at the very end the last one. The one that was picked stays marked until
    /// the changes are scrolled: it may be too near the end to come to the top.
    private func follow() {
        guard page.side == .changes, !tops.isHeld else { return }
        let at = tops.isAtEnd ? files.last : files.last { tops.isAbove[$0.path] == true }
        if let at, at.path != page.currentFile { page.currentFile = at.path }
    }

    private func go(to request: FileRequest, _ proxy: ScrollViewProxy) {
        guard let index = files.firstIndex(where: { $0.path == request.path }) else { return }
        tops.isHeld = true
        tops.quietUntil = .distantFuture
        if index >= fileLimit { fileLimit = index + Self.firstFiles / 2 }
        var target = files[index].id, anchor = UnitPoint.top
        func row(of thread: String) -> ChangesRow? { rows(of: files[index]).first { $0.holds(thread) } }
        // It may be under a line that isn't made yet, in a long file.
        if let id = request.thread, row(of: id) == nil { limits[request.path] = Int.max }
        if let id = request.thread, let row = row(of: id) {
            target = row.id
            anchor = UnitPoint(x: 0, y: 0.3)
        } else if request.thread == nil, index > 0, let above = page.files.first(where: { $0.path == files[index - 1].path }), page.isFolded(above) {
            // A folded file right above stays in sight.
            target = files[index - 1].id
        }
        Task {
            await proxy.bring(target, to: anchor) { page.fileRequest == request }
            // (Another request takes over; without one the page was left.)
            if page.fileRequest == request || page.fileRequest == nil { tops.quietUntil = .now + 0.2 }
        }
    }

    /// The box a comment on lines is written in, and the lines it's about.
    private var openBox: OpenBox? {
        page.linePlaces.lazy.compactMap { path, places in places.first { $0.isOpen && $0.line != nil }.map { OpenBox(path: path, place: $0) } }.first
    }

    private struct OpenBox: Equatable {
        var path: String
        var place: OpenPullRequest.LinePlace
    }

    /// It comes under its line, which may have been the last one in sight: as little as it takes to see all of it.
    private func show(_ box: OpenBox, _ proxy: ScrollViewProxy) {
        let row = box.path + "|" + box.place.id.uuidString
        Task {
            for wait in [0, 40, 120] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard openBox == box else { return }
                proxy.scrollTo(row)
            }
        }
    }

    // MARK: Rows

    private func rows(of file: ReviewFile) -> [ChangesRow] {
        let places = page.threadPlaces[file.path]
        /// What you're writing on it: under its lines, and what has none here at the top.
        var written = page.commit == nil ? page.linePlaces[file.path] ?? [] : []
        func key(_ id: String) -> String { file.path + "|" + id }
        let lines = lineRows(of: file, places, &written)
        var rows: [ChangesRow] = []
        if let places {
            if !places.outdated.isEmpty {
                let isOpen = page.filesWithOutdated.contains(file.path)
                rows.append(ChangesRow(id: key("outdated"), content: .outdated(file.path, count: places.outdated.count, isOpen: isOpen)))
                if isOpen { rows.append(ChangesRow(id: key("old"), content: .threads(places.outdated, .file))) }
            }
            if !places.onFile.isEmpty { rows.append(ChangesRow(id: key("file"), content: .threads(places.onFile, .file))) }
        }
        rows += written.map { ChangesRow(id: key($0.id.uuidString), content: .writing($0.id, .file)) }
        return rows + lines + [ChangesRow(id: key("end"), content: .end)]
    }

    /// The lines, each with what's under it. What of `written` is under one of them is taken out of it.
    private func lineRows(of file: ReviewFile, _ places: FileThreads?, _ written: inout [OpenPullRequest.LinePlace]) -> [ChangesRow] {
        func key(_ id: String) -> String { file.path + "|" + id }
        if let special = file.special { return [ChangesRow(id: key("special"), content: .special(file, special))] }
        let diff = rowCache.rows(for: file, layout: layout, limit: limits[file.path] ?? Self.lineLimit, words: words, syntax: syntax)
        var rows: [ChangesRow] = []
        rows.reserveCapacity(diff.count)
        let lit = written.first(where: \.isOpen).flatMap { place in place.line.map { (side: place.side, lines: min(place.firstLine ?? $0, $0) ... $0) } }
        /// The last new line above, for the removed ones between the lines that are lit.
        var above: Int?
        func isLit(_ side: ReviewThread.Side, _ line: Int?) -> Bool { lit.map { lit in lit.side == side && (line.map(lit.lines.contains) ?? false) } ?? false }
        /// With more lines around the changes than GitHub shows, not all of them are its lines.
        let showsMore = AppSettings.diffContext > ReviewHunk.contextOnGitHub
        var gitHubLines = GitHubLines()
        for item in diff {
            var row = ChangesRow(id: key(item.id), content: .diff(item))
            if showsMore {
                switch item {
                case .unified(_, let line, let hunk, _, _): row.isOnGitHub = gitHubLines.has(line, in: hunk)
                case .split(_, let left, let right, let hunk, _, _): row.isOnGitHub = (right ?? left).map { gitHubLines.has($0, in: hunk) } ?? true
                case .header, .note, .more: break
                }
            }
            if lit != nil {
                switch item {
                case .unified(_, let line, _, _, _):
                    if line.kind == .deletion {
                        row.lights.left = isLit(.old, line.oldNumber) || (lit?.side == .new && above.map { above in lit.map { $0.lines.contains(above) && above < $0.lines.upperBound } ?? false } ?? false)
                    } else {
                        row.lights.left = isLit(.new, line.newNumber)
                        above = line.newNumber
                    }
                case .split(_, let left, let right, _, _, _): row.lights = (left?.kind == .deletion && isLit(.old, left?.oldNumber), isLit(.new, right?.newNumber))
                case .header, .note, .more: break
                }
            }
            rows.append(row)
            guard places?.onLines.isEmpty == false || !written.isEmpty else { continue }
            func add(_ side: ReviewThread.Side, _ line: Int?, _ place: ThreadPlacement) {
                guard let line else { return }
                if let threads = places?.onLines[DiffPlace(side: side, line: line)] {
                    rows.append(ChangesRow(id: key("\(side.rawValue)\(line)"), content: .threads(threads, place)))
                }
                for one in written where one.side == side && one.line == line { rows.append(ChangesRow(id: key(one.id.uuidString), content: .writing(one.id, place))) }
                written.removeAll { $0.side == side && $0.line == line }
            }
            switch item {
            case .unified(_, let line, _, _, _):
                if line.kind != .addition { add(.old, line.oldNumber, .unified) }
                if line.kind != .deletion { add(.new, line.newNumber, .unified) }
            case .split(_, let left, let right, _, _, _):
                add(.old, left?.oldNumber, .left)
                add(.new, right?.newNumber, .right)
            case .header, .note, .more: break
            }
        }
        return rows
    }

    @ViewBuilder
    private var end: some View {
        let files = page.files, paths = Set(self.files.map(\.path))
        let strays = page.commit == nil ? page.linePlaces.filter { !paths.contains($0.key) }.flatMap(\.value) : []
        VStack(alignment: .leading, spacing: z(14)) {
            if !strays.isEmpty { StrayDrafts(page: page, ids: strays.map(\.id)) }
            HStack(spacing: z(8)) {
                if page.canMarkViewed, !files.isEmpty, files.allSatisfy(\.isViewed) {
                    Text(files.count == 1 ? "You’ve viewed the only file." : "You’ve viewed all \(files.count) files.").font(KFont.weighted(12.5, 0.35)).padding(.trailing, z(6))
                    if page.canReview { PrimaryButton(title: "Review…", action: review) }
                }
                GhostButton(title: "Back to Conversation") { page.side = .conversation }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, z(16))
        .padding(.vertical, z(18))
    }
}

/// Which headers are at the top, in a box: they change while the changes scroll, and nothing is drawn from them.
@MainActor
private final class HeaderTops {
    var isAbove: [String: Bool] = [:]
    var isAtEnd = false
    /// A file was picked (or is the first one), and nothing has been scrolled since.
    var isHeld = true
    /// Until then a scroll is the way to what was picked.
    var quietUntil = Date.distantPast
}

/// The lines of a file that GitHub's diff has (`ReviewHunk.onGitHub`), for its rows. They come hunk by hunk, so what was found
/// out about one is good until the next. (Made anew for each file: hunks are only told apart within one.)
private struct GitHubLines {
    private var hunk: String?
    private var there: [Bool] = []

    mutating func has(_ line: DiffLine, in hunk: ReviewHunk) -> Bool {
        if hunk.id != self.hunk {
            self.hunk = hunk.id
            there = hunk.onGitHub
        }
        // (A line's `id` is its place in the hunk.)
        return there.indices.contains(line.id) && there[line.id]
    }
}

// MARK: - A row

/// Where conversations stand under the lines they're about.
enum ThreadPlacement: Hashable {
    case file, unified
    /// Under the old or the new side.
    case left, right
}

private struct ChangesRow: Identifiable {
    enum Content {
        case diff(DiffRowItem)
        case special(ReviewFile, SpecialFile)
        case outdated(String, count: Int, isOpen: Bool)
        case threads([ReviewThread], ThreadPlacement)
        /// A comment that isn't sent: its box, or a row that leads back to it.
        case writing(UUID, ThreadPlacement)
        /// The line under the file.
        case end
    }

    let id: String
    let content: Content
    /// A comment is being written about this line (its left or its right side).
    var lights = (left: false, right: false)
    /// GitHub's diff has the line, so there can be comments on it.
    var isOnGitHub = true

    func holds(_ thread: String) -> Bool {
        if case .threads(let threads, _) = content { threads.contains { $0.id == thread } } else { false }
    }
}

/// One view for each row, whatever it is (`DiffRowView` says why).
private struct ChangesRowView: View {
    let row: ChangesRow
    let repository: RepositoryModel
    let page: OpenPullRequest
    let now: Date
    let showMore: () -> Void

    var body: some View {
        VStack(spacing: 0) { content }
    }

    @ViewBuilder
    private var content: some View {
        switch row.content {
        case .diff(let item):
            DiffRowContent(item: item, repository: repository, commenting: commenting(item), onShowMore: showMore)
        case .special(let file, let special):
            SpecialFileView(file: file, special: special, repository: repository, inList: true)
        case .outdated(let path, let count, let isOpen):
            OutdatedRow(count: count, isOpen: isOpen) {
                if isOpen { page.filesWithOutdated.remove(path) } else { page.filesWithOutdated.insert(path) }
            }
        case .threads(let threads, let placement):
            PlacedUnderLines(placement: placement) {
                ForEach(threads) { PullRequestThreadView(repository: repository, page: page, thread: $0, now: now, isInChanges: true) }
            }
        case .writing(let id, let placement):
            PlacedUnderLines(placement: placement) { LineCommentView(page: page, id: id) }
        case .end:
            K.sep.frame(height: 1)
        }
    }

    private func commenting(_ item: DiffRowItem) -> LineCommenting? {
        guard page.canCommentOnLines, row.isOnGitHub else { return nil }
        let path: String
        switch item {
        case .unified(_, _, let hunk, _, _): path = hunk.path
        case .split(_, _, _, let hunk, _, _): path = hunk.path
        case .header, .note, .more: return nil
        }
        var commenting = LineCommenting(lights: row.lights) { [page] side, line, isShifted in page.write(on: path, side: side, line: line, extending: isShifted) }
        #if DEBUG
        let shown = page.debugPlus.split(separator: " ", maxSplits: 2)
        if shown.count == 3, shown[2] == path, let line = Int(shown[1]) { commenting.shownPlus = (shown[0] == "old" ? .old : .new, line) }
        #endif
        return commenting
    }
}

/// Comments that weren't sent about files that aren't in the changes anymore, or while there are no changes to show: their
/// texts can still be had.
private struct StrayDrafts: View {
    let page: OpenPullRequest
    let ids: [UUID]
    /// Their files aren't in the changes. (Else that isn't known.)
    var isLost = true

    var body: some View {
        VStack(alignment: .leading, spacing: z(8)) {
            Text((ids.count == 1 ? "A comment you didn’t send is " : "\(ids.count) comments you didn’t send are ")
                + (!isLost ? "still here" : ids.count == 1 ? "about a file that isn’t in the changes anymore" : "about files that aren’t in the changes anymore"))
                .font(.system(size: z(12)))
                .foregroundStyle(K.label2)
            ForEach(page.lineDrafts.filter { ids.contains($0.id) }) { line in
                if let written = page.lineTexts[line.id] { LineDraftRow(page: page, line: line, written: written, isStray: true) }
            }
        }
        .frame(maxWidth: z(620), alignment: .leading)
        .debugFrame("strayDrafts")
    }
}

/// `.thrrow`: something between the lines of a diff, under the side it's about.
struct PlacedUnderLines<Content: View>: View {
    let placement: ThreadPlacement
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) {
            if placement == .right { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
            VStack(alignment: .leading, spacing: z(8)) { content }
                .frame(maxWidth: z(620), alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, z(placement == .unified ? 110 : placement == .left ? 54 : placement == .right ? 10 : 16))
                .padding(.trailing, z(placement == .left ? 10 : 16))
            if placement == .left { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
        }
        .padding(.top, z(8))
        .padding(.bottom, z(10))
        .background(K.alt)
        .overlay(alignment: .top) { K.sep.frame(height: 1) }
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
    }
}

/// `.fold`: the conversations on an earlier version of the file, in one line.
private struct OutdatedRow: View {
    let count: Int
    let isOpen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: z(8)) {
                WordChip(text: "Outdated", look: .attention)
                Text(Formatters.count(count, "conversation", "conversations") + " on an earlier version of this file")
                    .font(.system(size: z(12)))
                    .foregroundStyle(K.label2)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(isOpen ? "Hide" : "Show").font(KFont.weighted(12, 0.35)).foregroundStyle(K.accentText)
            }
            .padding(.leading, z(16))
            .padding(.trailing, z(14))
            .frame(height: z(32))
            .background(hovering ? K.hover : .clear)
            .background(K.alt)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityValue(isOpen ? "Open" : "Folded")
    }
}

/// `.sfh`: a file's header, which stays on top while its changes pass: a chevron folds it.
private struct ChangesFileHeader: View {
    let page: OpenPullRequest
    let file: OpenPullRequest.File
    let isFolded: Bool

    var body: some View {
        HStack(spacing: z(8)) {
            Icon(Icons.chevronDown, size: 10)
                .foregroundStyle(K.label2)
                .rotationEffect(.degrees(isFolded ? -90 : 0))
                .frame(width: z(18), height: z(22))
                .plainPress(size: CGSize(width: z(18), height: z(22))) { page.toggleFold(file) }
                .help(isFolded ? "Show this file" : "Fold this file")
                .accessibilityLabel(isFolded ? "Show this file" : "Fold this file")
                .padding(.leading, -z(6))
            HStack(spacing: z(8)) {
                StatusTile(letter: file.letter)
                FilePathText(path: file.path, nameWeight: .semibold, size: 13)
            }
            .opacity(file.isViewed ? 0.5 : 1)
            Spacer(minLength: 0)
            LineCounts(additions: file.additions, deletions: file.deletions).opacity(file.isViewed ? 0.5 : 1)
            if page.canCommentOnLines { CommentOnFile { page.write(on: file.path, line: nil) } }
            if page.canMarkViewed { ViewedToggle(isOn: file.isViewed) { page.setViewed(!file.isViewed, [file.path]) }.disabled(!page.canSend) }
        }
        .padding(.leading, z(16))
        .padding(.trailing, z(14))
        .frame(height: z(36))
        .background(K.inspector)
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
        .help(file.path)
    }
}

/// `.fcmt`: a comment on the whole file. (Not a `Button`, like everything in this list: `plainPress`.)
private struct CommentOnFile: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Icon(Icons.comment, size: 14)
            .foregroundStyle(hovering ? K.label : K.label2)
            .frame(width: z(24), height: z(24))
            .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(hovering ? K.hover : .clear))
            .plainPress(size: CGSize(width: z(24), height: z(24)), action: action)
            .onHover { hovering = $0 }
            .help("Comment on this file")
            .accessibilityLabel("Comment on this file")
    }
}

/// `.fview`: marks a file as viewed, which folds it.
private struct ViewedToggle: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: z(5)) {
            CheckMark(isOn: isOn, size: 12)
            Text("Viewed").font(.system(size: z(11.5), weight: .semibold)).foregroundStyle(isOn ? K.accentText : K.label2)
        }
        .padding(.leading, z(6))
        .padding(.trailing, z(8))
        .frame(height: z(22))
        .background {
            let shape = RoundedRectangle(cornerRadius: z(6), style: .continuous)
            if isOn { shape.fill(K.accentSoft) } else { shape.strokeBorder(K.sepStrong, lineWidth: 1) }
        }
        .fixedSize()
        .plainPress(size: Self.size, action: action)
        .help(isOn ? "Marks it as not viewed and shows it again" : "Folds the file and marks it as viewed. Only you see this.")
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private static var size: CGSize {
        let text = NSAttributedString(string: "Viewed", attributes: [.font: NSFont.systemFont(ofSize: z(11.5), weight: .semibold)])
        return CGSize(width: text.size().width.rounded(.up) + z(12 + 5 + 14), height: z(22))
    }
}

/// `.qsk`: the changes are on their way.
private struct ChangesSkeleton: View {
    let text: String
    private static let widths: [CGFloat?] = [nil, 0.72, 0.54, 0.66, 0.38, nil, 0.61, 0.47]

    var body: some View {
        VStack(alignment: .leading, spacing: z(10)) {
            HStack(spacing: z(8)) {
                Spinner(size: 12)
                Text(text).font(.system(size: z(12.5))).foregroundStyle(K.label2)
            }
            .padding(.bottom, z(4))
            ForEach(Self.widths.indices, id: \.self) { index in
                GeometryReader { room in
                    RoundedRectangle(cornerRadius: z(4)).fill(K.hover)
                        .frame(width: room.size.width * (Self.widths[index] ?? 1))
                }
                .frame(height: z(Self.widths[index] == nil ? 26 : 11))
            }
        }
        .padding(z(16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement()
        .accessibilityLabel(text)
    }
}
