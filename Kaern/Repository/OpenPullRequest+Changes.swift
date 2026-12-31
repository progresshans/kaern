import Foundation
import KaernKit

/// The files of an open pull request: what its list shows, in folders from nine files on.
extension OpenPullRequest {
    struct File: Identifiable, Equatable {
        var path: String
        /// "M", "A", "D", "R".
        var letter: String
        var additions: Int
        var deletions: Int
        var isViewed = false
        /// It was viewed, and changed since.
        var changedSinceViewed = false
        /// Conversations on it: all, the unresolved ones, and where a click on their number goes.
        var threads = 0
        var unresolved = 0
        var firstThread: String?

        var id: String { path }
        var folder: String {
            let folder = (path as NSString).deletingLastPathComponent
            return folder.isEmpty ? "" : folder + "/"
        }
        var name: String { (path as NSString).lastPathComponent }
    }

    struct Folder: Identifiable, Equatable {
        /// "Sources/Marker/"; "" is the repository's own folder.
        var path: String
        var count: Int
        var viewed: Int
        var isFolded: Bool

        var id: String { "folder:" + path }
    }

    enum FileRow: Identifiable, Equatable {
        case folder(Folder)
        case file(File)

        var id: String {
            switch self {
            case .folder(let folder): folder.id
            case .file(let file): file.id
            }
        }
    }

    /// From nine files on they're under their folders, with a filter and Hide Viewed over them.
    var hasManyFiles: Bool { files.count > 8 }
    var viewedCount: Int { files.count(where: \.isViewed) }
    /// Marking files as viewed is for reviewing: on an open pull request that isn't yours, with all of its changes showing.
    var canMarkViewed: Bool { isOpen && pull?.isYours == false && commit == nil }

    /// The rows of the file list, and how many viewed files the filter hides.
    var fileRows: (rows: [FileRow], hidden: Int) {
        guard hasManyFiles else { return (files.map(FileRow.file), 0) }
        let query = fileQuery.trimmingCharacters(in: .whitespaces)
        let current = side == .changes ? currentFile : nil
        var hidden = 0
        var order: [String] = [], byFolder: [String: [File]] = [:]
        for file in files {
            if !query.isEmpty, !file.path.localizedCaseInsensitiveContains(query) { continue }
            if hidesViewed, file.isViewed, file.path != current {
                hidden += 1
                continue
            }
            if byFolder[file.folder] == nil { order.append(file.folder) }
            byFolder[file.folder, default: []].append(file)
        }
        let all = Dictionary(grouping: files, by: \.folder)
        var rows: [FileRow] = []
        for path in order {
            let isFolded = query.isEmpty && foldedFolders.contains(path)
            rows.append(.folder(Folder(path: path, count: all[path]?.count ?? 0, viewed: all[path]?.count(where: \.isViewed) ?? 0, isFolded: isFolded)))
            if !isFolded { rows += (byFolder[path] ?? []).map(FileRow.file) }
        }
        return (rows, hidden)
    }

    /// The files from what GitHub says, with their conversations; one commit's from its changes.
    func updateFiles() {
        updateThreadPlaces()
        defer {
            if side == .changes, !files.contains(where: { $0.path == currentFile }) { currentFile = files.first?.path }
        }
        guard let details else {
            files = []
            return
        }
        if commit != nil {
            files = (changes?.files ?? []).map { File(path: $0.path, letter: $0.letter, additions: $0.additions, deletions: $0.deletions) }
            return
        }
        var threads: [String: [ReviewThread]] = [:]
        for thread in details.sharedThreads { threads[thread.path, default: []].append(thread) }
        files = details.files.map { file in
            let letter = switch file.kind {
            case .added: "A"
            case .deleted: "D"
            case .renamed: "R"
            case .copied: "A"
            case .modified, .changed: "M"
            }
            let here = threads[file.path] ?? []
            return File(path: file.path, letter: letter, additions: file.additions, deletions: file.deletions, isViewed: file.viewed == .yes,
                        changedSinceViewed: file.viewed == .changedSince, threads: here.count, unresolved: here.count { !$0.isResolved },
                        firstThread: (here.first { !$0.isResolved } ?? here.first)?.id)
        }
    }

    // MARK: Going to a file

    /// The changes come up at a file, from the list. One that's folded because you viewed it opens.
    func show(file path: String) {
        currentFile = path
        if let file = files.first(where: { $0.path == path }), isFolded(file) { folds[path] = false }
        side = .changes
        fileRequest = FileRequest(path: path)
    }

    /// ‹ and › in the bar.
    func stepFile(_ offset: Int) {
        let index = files.firstIndex { $0.path == currentFile } ?? 0
        if files.indices.contains(index + offset) { show(file: files[index + offset].path) }
    }

    /// ↑ and ↓ in the list: the file before or after the current one, of those it shows.
    func step(_ offset: Int) -> String? {
        let shown = fileRows.rows.compactMap { if case .file(let file) = $0 { file.path } else { nil } }
        guard !shown.isEmpty else { return nil }
        let index = side == .changes ? shown.firstIndex { $0 == currentFile } : nil
        let next = shown[ArrowKeyStep.target(from: index, by: offset, count: shown.count)]
        if side != .changes || next != currentFile { show(file: next) }
        return next
    }
}

/// A file the changes are to go to (each one is another request, so the same file can be asked for again).
struct FileRequest: Equatable {
    let id = UUID()
    var path: String
    /// A conversation in it to show.
    var thread: String?
}

// MARK: - The changes themselves

/// A pull request's changes, as git has them here: the diff GitHub shows, from where its branch left the base branch.
struct PullRequestChanges: Equatable {
    /// What they were made from and how, to tell whether they're still the ones to show.
    var key: String
    var base: String
    var head: String
    var files: [ReviewFile]
}

/// Which side of which line something is on.
struct DiffPlace: Hashable {
    var side: ReviewThread.Side
    var line: Int
}

/// The conversations on a file, by where they go in its changes.
struct FileThreads: Equatable {
    /// About the file as a whole, or about lines its changes don't show.
    var onFile: [ReviewThread] = []
    /// About lines that changed since.
    var outdated: [ReviewThread] = []
    var onLines: [DiffPlace: [ReviewThread]] = [:]
}

extension OpenPullRequest {
    enum ChangesStage: Equatable {
        /// Not asked for yet.
        case none
        /// With what's being done.
        case loading(String)
        case ready
        case failed(String)
    }

    /// The changes came to the center, the pull request has new commits, another commit was picked, or a diff setting changed.
    /// `again`: also when they're the ones that show, for a comment that isn't where they have its lines.
    func loadChanges(again: Bool = false) {
        guard side == .changes || changesStage != .none, let details, let git = pulls?.git else { return }
        let base = details.baseCommit, head = details.pull.headCommit
        let settings = "\(DiffPreferences.ignoresWhitespace):\(AppSettings.diffContext)"
        let key = commit.map { "commit:\($0):\(settings)" } ?? "\(base):\(head):\(settings)"
        guard loadingChanges != key else { return }
        changesTask?.cancel()
        guard again || changes?.key != key else {
            // A setting was turned back before the other changes were here: what shows is right again.
            loadingChanges = nil
            return
        }
        loadingChanges = key
        // The changes from before stay until the new ones are here (more commits, another setting); another commit's don't.
        let keepsOld = changes.map { $0.key.hasPrefix("commit:") == key.hasPrefix("commit:") && commit == nil } ?? false
        if !keepsOld {
            changes = nil
            changesStage = .loading("Loading the changes…")
        }
        let ignoresWhitespace = DiffPreferences.ignoresWhitespace, context = AppSettings.diffContext
        let remote = pulls?.remote(of: source), commit = commit, number = number, baseBranch = details.pull.baseBranch
        changesTask = Task { [weak self] in
            do {
                let made = try await GitCommandTrigger.$current.withValue(GitCommandTrigger("Pull request › Changes")) { () async throws -> PullRequestChanges in
                    let wanted = [head, base] + (commit.map { [$0] } ?? [])
                    let missing = try await git.missingCommits(wanted)
                    if !missing.isEmpty {
                        guard let remote else { throw NoChanges.noRemote }
                        if self?.changes == nil { self?.changesStage = .loading("Fetching #\(number) from \(remote.title)…") }
                        try await git.fetchCommits(missing, from: remote.address, refs: ["refs/pull/\(number)/head", "refs/heads/\(baseBranch)"])
                    }
                    let from: String?, to: String
                    if let commit {
                        from = try await git.parent(of: commit)
                        to = commit
                    } else {
                        guard let beginning = try await self?.beginning(of: head, from: base, in: git) else { throw CancellationError() }
                        from = beginning
                        to = head
                    }
                    // (Not here only in a shallow clone, whose history stops after it.)
                    if let from, try await !git.missingCommits([from]).isEmpty {
                        guard let remote else { throw NoChanges.noRemote }
                        try await git.fetchCommitAlone(from, from: remote.address)
                    }
                    let diffs = try await git.diffs(from: from, to: to, ignoringWhitespace: ignoresWhitespace, contextLines: context)
                    return PullRequestChanges(key: key, base: from ?? "", head: to, files: diffs.map { ReviewFile(committed: $0, from: from, to: to) })
                }
                // Comments on lines that aren't sent go along with their lines. (Again when one was begun or changed meanwhile.)
                var drafts: [PullRequestDraft.OnLines], moved: [UUID: PullRequestDraft.OnLines] = [:]
                repeat {
                    drafts = commit == nil ? self?.lineDrafts ?? [] : []
                    moved = await Self.moved(drafts, to: made, base: base, in: git)
                } while commit == nil && !Task.isCancelled && self.map { $0.lineDrafts != drafts } == true
                guard let self, !Task.isCancelled else { return }
                changes = made
                changesStage = .ready
                if !moved.isEmpty { lineDrafts = lineDrafts.map { moved[$0.id] ?? $0 } }
                updateLinePlaces()
                // Its commits are here now.
                findConflicts()
            } catch {
                guard let self, !Task.isCancelled else { return }
                // What shows from before is still what it was.
                changesStage = changes != nil ? .ready : .failed(reason(error))
            }
            self?.loadingChanges = nil
            self?.updateFiles()
        }
    }

    /// The commit the changes to `head` begin at, as on GitHub: the last one it has in common with the base branch, whose tip is
    /// `base`. In a shallow clone git may not find that, or take an earlier one for it, so GitHub is asked.
    func beginning(of head: String, from base: String, in git: GitRepository) async throws -> String {
        let found = await git.mergeBase(base, head)
        guard git.isShallow else {
            guard let found else { throw NoChanges.nothingInCommon }
            return found
        }
        if let known = beginnings[base + head] { return known }
        do {
            guard let pulls else { throw CancellationError() }
            let answer = try await pulls.ask(about: source, as: login) { [source] in try await $0.mergeBase(of: source.fullName, base, head) }
            beginnings[base + head] = answer
            return answer
        } catch {
            guard let found else { throw NoChanges.unknownBeginning }
            return found
        }
    }

    /// Why there are none to show, when it isn't git that says so.
    private enum NoChanges: Error {
        /// The pull request isn't on one of the remotes.
        case noRemote
        /// Its branch and the base branch have no commit in common.
        case nothingInCommon
        /// In a shallow clone only GitHub knows the commit they begin at, and it didn't say.
        case unknownBeginning
    }

    /// Where comments on lines of earlier changes are in these, by their drafts. One whose lines changed since, or aren't in the
    /// changes anymore, isn't in the answer: it stays with its commit.
    private static func moved(_ drafts: [PullRequestDraft.OnLines], to made: PullRequestChanges, base: String, in git: GitRepository) async -> [UUID: PullRequestDraft.OnLines] {
        /// What they went from and to. Either may be another one while the other stays.
        struct Ends: Hashable { var base: String?, commit: String }
        var moved: [UUID: PullRequestDraft.OnLines] = [:]
        let now = Ends(base: made.base, commit: made.head), files = Dictionary(made.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        for (ends, drafts) in Dictionary(grouping: drafts.filter { $0.line != nil }, by: { Ends(base: $0.base, commit: $0.commit) }) where ends != now {
            // The old side's lines are counted where the branch left its base, in a file that may have had another name.
            func name(_ draft: PullRequestDraft.OnLines) -> String { draft.side == .old ? files[draft.path]?.sides.oldPath ?? draft.path : draft.path }
            let paths = Array(Set(drafts.map(name)))
            let moves = await GitCommandTrigger.$current.withValue(.background("Pull requests")) { () async -> (old: [String: LineMoves], new: [String: LineMoves])? in
                var from = ends.base
                if from == nil { from = ends.commit == made.head ? made.base : await git.mergeBase(base, ends.commit) }
                guard let from, let new = try? await git.lineMoves(in: paths, from: ends.commit, to: made.head),
                      let old = try? await git.lineMoves(in: paths, from: from, to: made.base) else { return nil }
                return (old, new)
            }
            guard let moves else { continue }
            for draft in drafts {
                guard let last = draft.line, let file = files[draft.path],
                      let lines = ((draft.side == .old ? moves.old : moves.new)[name(draft)] ?? LineMoves()).lines(min(draft.firstLine ?? last, last) ... last),
                      file.takes(lines, draft.side) else { continue }
                var there = draft
                there.line = lines.upperBound
                there.firstLine = draft.firstLine.map { _ in lines.lowerBound }
                there.begunAt = draft.begunAt.map { $0 == last ? lines.upperBound : lines.lowerBound }
                there.commit = made.head
                there.base = made.base
                moved[draft.id] = there
            }
        }
        return moved
    }

    private func reason(_ error: any Error) -> String {
        switch error {
        case NoChanges.noRemote: return "None of this repository’s remotes is the one the pull request is on."
        case NoChanges.nothingInCommon: return "Its branch has no commit in common with \(details?.pull.baseBranch ?? "the base branch")."
        case NoChanges.unknownBeginning:
            return "This clone has only a part of its history, and not the commit where the pull request begins. GitHub couldn’t say which one that is. Fetch Full History, at the end of the graph, gets it."
        default: break
        }
        guard let error = error as? GitError,
              let failure = GitFailure.explain(arguments: error.arguments, errorOutput: error.message, status: error.status) else { return error.localizedDescription }
        return FailureHelp.make(failure, repositoryPath: nil, repositoryName: source.name, auto: false).message
    }

    // MARK: Where the conversations go

    /// Sorts the conversations into the files and lines they're about.
    func updateThreadPlaces() {
        guard let details, commit == nil else {
            if !threadPlaces.isEmpty { threadPlaces = [:] }
            return
        }
        var places: [String: FileThreads] = [:]
        let files = Dictionary((changes?.files ?? []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        for (path, threads) in Dictionary(grouping: details.threads, by: \.path) {
            var here = FileThreads()
            var shown: Set<DiffPlace> = []
            for hunk in files[path]?.hunks ?? [] {
                for line in hunk.hunk.lines {
                    if let number = line.oldNumber, line.kind != .addition { shown.insert(DiffPlace(side: .old, line: number)) }
                    if let number = line.newNumber, line.kind != .deletion { shown.insert(DiffPlace(side: .new, line: number)) }
                }
            }
            for thread in threads {
                if thread.isOnFile {
                    here.onFile.append(thread)
                } else if thread.isOutdated || thread.line == nil {
                    here.outdated.append(thread)
                } else if let line = thread.line, shown.contains(DiffPlace(side: thread.side, line: line)) {
                    here.onLines[DiffPlace(side: thread.side, line: line), default: []].append(thread)
                } else {
                    here.onFile.append(thread)
                }
            }
            places[path] = here
        }
        if places != threadPlaces { threadPlaces = places }
    }

    // MARK: Folding

    /// A file you viewed is folded until you open it, and any other is open until you fold it.
    func isFolded(_ file: File) -> Bool { folds[file.path] ?? file.isViewed }

    func toggleFold(_ file: File) { folds[file.path] = !isFolded(file) }

    /// Goes to a conversation in the changes.
    func show(thread: ReviewThread) {
        if let details, !details.isPartial, !details.files.contains(where: { $0.path == thread.path }) {
            pulls?.repository?.showToast("\(thread.name) isn’t in the changes anymore")
            return
        }
        // It's in all of the changes, not in one commit's.
        show(commit: nil)
        currentFile = thread.path
        folds[thread.path] = false
        if thread.isResolved { unfoldedThreads.insert(thread.id) }
        if thread.isOutdated { filesWithOutdated.insert(thread.path) }
        side = .changes
        fileRequest = FileRequest(path: thread.path, thread: thread.id)
    }

    /// Shows only what one commit changes, or all of it again.
    func show(commit id: String?) {
        side = .changes
        guard id != commit else { return }
        commit = id
        currentFile = nil
        folds = [:]
        loadChanges()
        updateFiles()
        if let first = files.first { fileRequest = FileRequest(path: first.path) }
    }
}

extension ReviewFile {
    /// A file as it changes from one commit to another (`from` `nil`: all of it is new).
    init(committed diff: FileDiff, from: String?, to: String?) {
        let letter = diff.isNewFile ? "A" : diff.isDeletedFile ? "D" : diff.oldPath != nil ? "R" : "M"
        self.init(path: diff.path, letter: letter, additions: diff.additions, deletions: diff.deletions)
        hunks = diff.hunks.map { ReviewHunk(id: "c\($0.id)", hunk: $0, stage: .committed, path: diff.path) }
        if diff.isBinary { note = "Binary file" } else if diff.hunks.isEmpty { note = "No line changes (mode or type only)" }
        sides = FileSides(old: diff.isNewFile ? nil : from.map { .revision($0) }, new: diff.isDeletedFile ? nil : to.map { .revision($0) } ?? .workTree,
                          oldPath: diff.oldPath)
        special = SpecialFile.detect(path: diff.path, diff: diff)
        isLFS = diff.lfsChange != nil
    }

    /// GitHub takes a comment on these lines: its diff has them, in one piece.
    func takes(_ lines: ClosedRange<Int>, _ side: ReviewThread.Side) -> Bool {
        hunks.contains { hunk in
            func place(of number: Int) -> Int? {
                hunk.hunk.lines.firstIndex { side == .old ? $0.kind != .addition && $0.oldNumber == number : $0.kind != .deletion && $0.newNumber == number }
            }
            guard let first = place(of: lines.lowerBound), let last = place(of: lines.upperBound), first <= last else { return false }
            return hunk.onGitHub[first ... last].allSatisfy(\.self)
        }
    }
}

extension ReviewHunk {
    /// How many lines GitHub's diff has around a change.
    static let contextOnGitHub = 3

    /// Which of its lines GitHub's diff has, by their places in it: here there may be more of them around the changes. It takes
    /// comments on no others.
    var onGitHub: [Bool] {
        let lines = hunk.lines
        var has = Array(repeating: false, count: lines.count)
        for (at, line) in lines.enumerated() where line.isChange {
            for near in max(at - Self.contextOnGitHub, 0) ... min(at + Self.contextOnGitHub, lines.count - 1) { has[near] = true }
        }
        return has
    }
}
