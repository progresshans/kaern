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

    var body: some View {
        VStack(spacing: 0) {
            if let id = page.commit { strip(id) }
            switch page.changesStage {
            case .ready:
                if let files = page.changes?.files, !files.isEmpty {
                    // Another pull request, commit or visit: from the top, with nothing remembered.
                    ChangesList(repository: repository, page: page, files: files).id("\(page.number) \(page.visit) \(page.commit ?? "")")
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
        Text(page.commit == nil ? "This pull request changes no files" : "This commit changes no files")
            .font(.system(size: z(13), weight: .semibold))
            .foregroundStyle(K.label2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failure(_ why: String) -> some View {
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
        .padding(z(40))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The files, one under another.
private struct ChangesList: View {
    let repository: RepositoryModel
    let page: OpenPullRequest
    let files: [ReviewFile]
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
        return ScrollViewReader { proxy in
            ScrollView {
                TimelineView(.everyMinute) { _ in
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(files.prefix(fileLimit)) { file in
                            let shown = known[file.path] ?? OpenPullRequest.File(path: file.path, letter: file.letter, additions: file.additions, deletions: file.deletions)
                            let isFolded = page.isFolded(shown)
                            Section {
                                if !isFolded {
                                    ForEach(rows(of: file)) { row in
                                        ChangesRowView(row: row, repository: repository, page: page, now: .now) { limits[file.path] = Int.max }
                                    }
                                    K.sep.frame(height: 1)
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
                                    .id("file:" + file.path)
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
        var target = "file:" + request.path, anchor = UnitPoint.top
        if let id = request.thread, let row = rows(of: files[index]).first(where: { $0.holds(id) }) {
            target = row.id
            anchor = UnitPoint(x: 0, y: 0.3)
        } else if request.thread == nil, index > 0, let above = page.files.first(where: { $0.path == files[index - 1].path }), page.isFolded(above) {
            // A folded file right above stays in sight.
            target = "file:" + above.path
        }
        Task {
            await proxy.bring(target, to: anchor) { page.fileRequest == request }
            // (Another request takes over; without one the page was left.)
            if page.fileRequest == request || page.fileRequest == nil { tops.quietUntil = .now + 0.2 }
        }
    }

    // MARK: Rows

    private func rows(of file: ReviewFile) -> [ChangesRow] {
        let places = page.threadPlaces[file.path]
        var rows: [ChangesRow] = []
        func key(_ id: String) -> String { file.path + "|" + id }
        if let places {
            if !places.outdated.isEmpty {
                let isOpen = page.filesWithOutdated.contains(file.path)
                rows.append(ChangesRow(id: key("outdated"), content: .outdated(file.path, count: places.outdated.count, isOpen: isOpen)))
                if isOpen { rows.append(ChangesRow(id: key("old"), content: .threads(places.outdated, .file))) }
            }
            if !places.onFile.isEmpty { rows.append(ChangesRow(id: key("file"), content: .threads(places.onFile, .file))) }
        }
        if let special = file.special {
            rows.append(ChangesRow(id: key("special"), content: .special(file, special)))
            return rows
        }
        let diff = rowCache.rows(for: file, layout: layout, limit: limits[file.path] ?? Self.lineLimit, words: words, syntax: syntax)
        rows.reserveCapacity(rows.count + diff.count)
        for item in diff {
            rows.append(ChangesRow(id: key(item.id), content: .diff(item)))
            guard let places, !places.onLines.isEmpty else { continue }
            func add(_ side: ReviewThread.Side, _ line: Int?, _ place: ThreadPlacement) {
                guard let line, let threads = places.onLines[DiffPlace(side: side, line: line)] else { return }
                rows.append(ChangesRow(id: key("\(side.rawValue)\(line)"), content: .threads(threads, place)))
            }
            switch item {
            case .unified(_, let line, _, _, _):
                if line.kind != .addition { add(.old, line.oldNumber, .unified) }
                if line.kind != .deletion { add(.new, line.newNumber, .unified) }
            case .split(_, let left, let right, _, _, _, _):
                add(.old, left?.oldNumber, .left)
                add(.new, right?.newNumber, .right)
            case .header, .note, .more: break
            }
        }
        return rows
    }

    @ViewBuilder
    private var end: some View {
        let files = page.files
        HStack(spacing: z(8)) {
            if page.canMarkViewed, !files.isEmpty, files.allSatisfy(\.isViewed) {
                Text(files.count == 1 ? "You’ve viewed the only file." : "You’ve viewed all \(files.count) files.").font(KFont.weighted(12.5, 0.35)).padding(.trailing, z(6))
            }
            GhostButton(title: "Back to Conversation") { page.side = .conversation }
            Spacer(minLength: 0)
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
    }

    let id: String
    let content: Content

    func holds(_ thread: String) -> Bool {
        if case .threads(let threads, _) = content { threads.contains { $0.id == thread } } else { false }
    }
}

/// One view for each row, whatever it is: a lazy list has to make all of them first when some rows are two views.
private struct ChangesRowView: View {
    let row: ChangesRow
    let repository: RepositoryModel
    let page: OpenPullRequest
    let now: Date
    let showMore: () -> Void

    var body: some View {
        switch row.content {
        case .diff(let item):
            DiffRowView(item: item, repository: repository, onShowMore: showMore)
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
        }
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
        }
        .padding(.leading, z(16))
        .padding(.trailing, z(14))
        .frame(height: z(36))
        .background(K.inspector)
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
        .help(file.path)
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
