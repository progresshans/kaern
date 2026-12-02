import Foundation

// MARK: - Discard, with a copy kept first

/// What Discard threw away: a stash entry with the changes (made before anything changed) and
/// the patches ⌘Z applies to put them back.
public struct DiscardRecord: Sendable, Hashable {
    /// The stash entry Kaern made first, `nil` when git made none.
    public var stash: String?
    /// HEAD → index of the discarded files (empty when the staged part was kept).
    public var staged: Data
    /// Index → working tree of the discarded tracked files.
    public var unstaged: Data
    /// Untracked and ignored files that were deleted (their contents are in the stash's third parent).
    public var untracked: [String]
    /// Files a staged deletion had left on disk (`git rm --cached`, or a new file at a renamed one's old name).
    /// Their contents are in the stash's working-tree part. Unless the staged part was kept, HEAD's file is at
    /// these paths since, and ⌘Z's staged patch takes it away again before the file comes back.
    public var leftOnDisk: [String]
    public var paths: [String]
    /// Only the unstaged part was discarded ("Discard Unstaged Changes").
    public var keptStaged: Bool
}

extension GitRepository {
    /// Throws away the changes of `paths` after keeping a copy in the stash list (`message`).
    ///
    /// What each path is comes from git here, not from the caller's list. `git status` says less than there can be:
    /// a path is in it twice when a staged deletion left the file on disk (`git rm --cached`, or a new file at a
    /// renamed one's old name), an ignored file isn't in it at all, and neither is what a folder in a deleted
    /// file's place holds. `git restore` writes over all of those without a word, so a file the index doesn't
    /// have is kept as a file of its own, and where something else would go, nothing is discarded.
    ///
    /// - Parameter keepingStaged: Only the unstaged changes go; what's staged stays.
    public func discard(paths: [String], keepingStaged: Bool, message: String) async throws -> DiscardRecord {
        let places = try await places(of: paths)
        let tracked = paths.filter { places.head.contains($0) || places.index.contains($0) }
        // What `git restore` writes: the index's files when the staged part stays, HEAD's otherwise.
        let written = tracked.filter { (keepingStaged ? places.index : places.head).contains($0) }
        // The patches hold what the index has of `paths`, so such a file can be in the way: it comes back.
        let inPatches = Set(tracked).intersection(places.index)
        for path in written {
            if let obstacle = obstacle(toWriting: path, besides: inPatches) {
                throw GitError(arguments: ["restore"], status: -1, message: obstacle)
            }
        }
        // The files the index doesn't have: one HEAD has was left by a staged deletion, the others are untracked
        // or ignored.
        let leftOnDisk = paths.filter { places.loose.contains($0) && places.head.contains($0) }
        let untracked = paths.filter { places.loose.contains($0) && !places.head.contains($0) }
        let staged = keepingStaged || tracked.isEmpty ? Data() : try await patch(paths: tracked, staged: true)
        let unstaged = tracked.isEmpty ? Data() : try await patch(paths: tracked, staged: false)
        let stash = try await snapshotStash(paths: paths, message: message, includeUntracked: !untracked.isEmpty)
        // git makes no stash before the first commit.
        guard stash != nil || (untracked.isEmpty && leftOnDisk.isEmpty && staged.isEmpty && unstaged.isEmpty) else {
            throw GitError(arguments: ["stash"], status: -1,
                           message: "Kaern can't keep a copy before the first commit, so it discarded nothing.")
        }
        if keepingStaged {
            try await discardUnstaged(written)
        } else {
            // The files HEAD hasn't go first. A folder of them can be where one of HEAD's files was, and once
            // git has put that file in the index, it finds no such paths there any more and stops.
            try await discardAll(tracked.filter { !places.head.contains($0) })
            try await discardAll(written)
        }
        // HEAD's file is at a staged deletion's path by now, unless the deletion stayed staged.
        for path in untracked + (keepingStaged ? leftOnDisk : []) {
            try FileManager.default.removeItem(at: root.appending(path: path))
        }
        return DiscardRecord(stash: stash, staged: staged, unstaged: unstaged, untracked: untracked, leftOnDisk: leftOnDisk,
                             paths: paths, keptStaged: keepingStaged)
    }

    /// Where git has each of `paths`: in HEAD, in the index, and on disk without being in the index (`loose`).
    private func places(of paths: [String]) async throws -> (head: Set<String>, index: Set<String>, loose: Set<String>) {
        guard !paths.isEmpty else { return ([], [], []) }
        let asked = Set(paths)
        let literal = Self.literal(paths)
        let index = Set(Records.splitNUL(try await git(["ls-files", "-z", "--"] + literal).stdout)).intersection(asked)
        var head: Set<String> = []
        if await resolve("HEAD") != nil {
            head = Set(Records.splitNUL(try await git(["ls-tree", "-r", "-z", "--name-only", "HEAD", "--"] + literal).stdout))
        }
        // The disk is asked for these, not `ls-files --others`: `git restore` writes to the file the disk finds at
        // a path, which on a disk that takes `Config` and `config` for one name can be spelled another way by now.
        let loose = asked.filter {
            guard !index.contains($0), let type = Self.fileType(at: root.appending(path: $0)) else { return false }
            return type != .typeDirectory
        }
        return (head.intersection(asked), index, loose)
    }

    /// Puts discarded changes back and drops the stash entry Discard made.
    public func restore(_ record: DiscardRecord) async throws {
        // Where Discard put HEAD's file itself, a file is there, and the staged patch takes it away.
        let rewritten = record.keptStaged ? [] : Set(record.leftOnDisk)
        for path in record.untracked + record.leftOnDisk {
            // A link counts as there whatever it points to, so this doesn't follow one.
            if !rewritten.contains(path), Self.fileType(at: root.appending(path: path)) != nil {
                throw GitError(arguments: ["restore"], status: -1,
                               message: "\(path) exists again, so Kaern can't put the discarded copy back.")
            }
            if let obstacle = obstacle(toWriting: path) {
                throw GitError(arguments: ["restore"], status: -1, message: obstacle)
            }
        }
        if !record.staged.isEmpty {
            try await apply(patchData: record.staged, index: true)
        }
        if !record.unstaged.isEmpty {
            try await apply(patchData: record.unstaged)
        }
        if !record.untracked.isEmpty, let stash = record.stash {
            try await git(["restore", "--source=\(stash)^3", "--worktree", "--"] + Self.literal(record.untracked))
        }
        if !record.leftOnDisk.isEmpty, let stash = record.stash {
            try await git(["restore", "--source=\(stash)", "--worktree", "--"] + Self.literal(record.leftOnDisk))
        }
        if let object = record.stash, let entry = await stash(withObject: object) {
            try await dropStash(entry)
        }
    }

    /// Discard again after ⌘Z (the same paths, as they are now).
    public func discardAgain(_ record: DiscardRecord, message: String) async throws -> DiscardRecord {
        try await discard(paths: record.paths, keepingStaged: record.keptStaged, message: message)
    }

    /// Keeps a copy of the changes of one file in the stash list, then throws away picked lines
    /// of its unstaged diff. Returns the stash and the patch that puts the lines back.
    public func discardLines(_ selection: [Int: Set<Int>], of diff: FileDiff, message: String) async throws -> (stash: String?, patch: String)? {
        guard diff.supportsPartialPatches, !diff.stagesWholeFile, diff.patch(picking: selection, reverse: true) != nil else { return nil }
        let stash = try await snapshotStash(paths: [diff.path], message: message, includeUntracked: false)
        guard let patch = try await discard(lines: selection, of: diff) else { return nil }
        return (stash, patch)
    }

    /// Drops the stash entry with commit `object` if it's still in the list.
    public func dropStash(object: String) async throws {
        if let entry = await stash(withObject: object) {
            try await dropStash(entry)
        }
    }
}

// MARK: - Restore a file as a commit has it

/// What Restore Version did to one file: what it took away first (`record`, nil when the file had no changes) and
/// the version it wrote, for ⌘Z.
public struct VersionRestore: Sendable, Hashable {
    public var path: String
    public var commit: String
    /// The file's own changes, kept in the stash list as Discard keeps them.
    public var record: DiscardRecord?
    /// The version's blob: ⌘Z takes the file back only while it's still that.
    public var blob: String
}

extension GitRepository {
    /// Puts the version `commit` has of `path` in the working tree, unstaged: the index keeps HEAD's. The file's own
    /// changes go to the stash list first (`message`), as Discard keeps them.
    public func restoreVersion(of path: String, at commit: String, message: String) async throws -> VersionRestore {
        guard let blob = await resolve("\(commit):\(path)") else {
            throw GitError(arguments: ["restore"], status: -1, message: "\(path) isn't in \(commit.prefix(7)).")
        }
        if let obstacle = obstacle(toWriting: path) {
            throw GitError(arguments: ["restore"], status: -1, message: obstacle)
        }
        let status = try await git(["status", "--porcelain=v2", "-z", "--untracked-files=all", "--", ":(literal)" + path])
        // Two entries when a staged deletion left the file on disk: the deletion, and the file as an untracked one.
        let entries = StatusParser.parse(status.stdout).entries.filter { $0.path == path }
        guard !entries.contains(where: \.isConflicted) else {
            throw GitError(arguments: ["restore"], status: -1, message: "\(path) has conflicts. Resolve them first.")
        }
        var keeps = !entries.isEmpty
        if !keeps, Self.fileType(at: root.appending(path: path)) != nil {
            // A file the index doesn't have and status didn't list: an ignored one (a config taken out of the
            // repository, say). What's in it is the user's own, as an untracked file's is.
            keeps = try await git(["ls-files", "-z", "--", ":(literal)" + path]).stdout.isEmpty
        }
        var record: DiscardRecord?
        if keeps {
            let paths = Set(entries.flatMap { [$0.path, $0.originalPath].compactMap { $0 } }).union([path]).sorted()
            record = try await discard(paths: paths, keepingStaged: false, message: message)
        }
        try await git(["restore", "--source=\(commit)", "--worktree", "--", ":(literal)" + path])
        return VersionRestore(path: path, commit: commit, record: record, blob: blob)
    }

    /// ⌘Z of Restore Version: the file as HEAD has it again (gone when HEAD hasn't it), then its own changes back.
    /// Refused once the file isn't that version any more.
    public func undoRestore(_ restore: VersionRestore) async throws {
        guard await workingBlob(of: restore.path) == restore.blob else {
            throw GitError(arguments: ["restore"], status: -1,
                           message: "\(restore.path) changed since, so Kaern won't take that version back.")
        }
        if await resolve("HEAD:\(restore.path)") != nil {
            try await git(["restore", "--source=HEAD", "--staged", "--worktree", "--", ":(literal)" + restore.path])
        } else {
            try await git(["rm", "--cached", "--quiet", "--ignore-unmatch", "--", ":(literal)" + restore.path])
            try FileManager.default.removeItem(at: root.appending(path: restore.path))
        }
        if let record = restore.record { try await self.restore(record) }
    }

    /// What is in the way of a file at `path`, as a sentence, `nil` when nothing is. `git restore` puts a file where
    /// it's told whatever is there: a folder at the path goes with all that's in it, and a file or a link where one
    /// of the path's folders has to be goes too, tracked or not, without a word. A folder with no file in it isn't
    /// in the way, and neither is a file among `kept`, which the caller puts back itself.
    private func obstacle(toWriting path: String, besides kept: Set<String> = []) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        var folder = ""
        for part in parts.dropLast() {
            folder += (folder.isEmpty ? "" : "/") + part
            // Not there: git makes the folders.
            guard let type = Self.fileType(at: root.appending(path: folder)) else { return nil }
            if type != .typeDirectory {
                return kept.contains(folder) ? nil : "\(folder) isn't a folder any more, and \(path) needs it to be one. Move it away first."
            }
        }
        let place = root.appending(path: path).path(percentEncoded: false)
        guard Self.fileType(at: root.appending(path: path)) == .typeDirectory,
              let inside = FileManager.default.enumerator(atPath: place) else { return nil }
        // Links aren't followed: one to a folder is a file here, as it is to git.
        for case let name as String in inside {
            let file = path + "/" + name
            if Self.fileType(at: root.appending(path: file)) != .typeDirectory, !kept.contains(file) {
                return "\(path) is a folder now. Move it away first."
            }
        }
        return nil
    }

    /// What is at `url` itself (a link isn't followed), `nil` when nothing is.
    static func fileType(at url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.type] as? FileAttributeType
    }

    /// The blob the file in the working tree would be stored as, `nil` without one. A symbolic link's blob is where
    /// it points, not what is there (which `git hash-object <path>` would read, or fail to for a link to nowhere).
    private func workingBlob(of path: String) async -> String? {
        let file = root.appending(path: path).path(percentEncoded: false)
        let output: GitOutput?
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: file) {
            output = try? await git(["hash-object", "--stdin"], input: Data(target.utf8))
        } else {
            output = try? await git(["hash-object", "--path=\(path)", "--", path])
        }
        return output?.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - .gitignore

/// A line added to the repository's `.gitignore`, with what the file held before (for ⌘Z).
public struct IgnoreEdit: Sendable, Hashable {
    public var pattern: String
    /// The file's contents before, `nil` when there was no `.gitignore`.
    public var previous: Data?
    /// What Kaern wrote: ⌘Z puts `previous` back only while the file still holds this.
    public var written: Data?
}

/// The patterns the Ignore menu offers for one path.
public struct IgnorePatterns: Sendable, Hashable {
    /// Only this file (`/notes.txt`, `docs/draft.md`).
    public var file: String
    /// Every file with its extension (`*.yml`), `nil` without one.
    public var fileExtension: String?
    /// Its folder (`.github/workflows/`), `nil` for a file at the top.
    public var folder: String?

    public init(path: String) {
        let name = (path as NSString).lastPathComponent
        let directory = (path as NSString).deletingLastPathComponent
        let escapedPath = IgnorePatterns.escape(path)
        // A pattern with a slash in it is relative to the .gitignore; a bare name matches at any depth.
        file = directory.isEmpty ? "/" + escapedPath : escapedPath
        let ext = (name as NSString).pathExtension
        fileExtension = ext.isEmpty || name.hasPrefix(".") && !name.dropFirst().contains(".") ? nil : "*." + IgnorePatterns.escape(ext)
        folder = directory.isEmpty ? nil : IgnorePatterns.folderPattern(directory)
    }

    /// A folder's pattern: "charts/vendor/" stays relative to the .gitignore (it has a slash),
    /// a folder at the top gets one in front ("/node_modules/") so it doesn't match deeper ones.
    public static func folderPattern(_ folder: String) -> String {
        let directory = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        let escaped = escape(directory) + "/"
        return directory.contains("/") ? escaped : "/" + escaped
    }

    /// Backslash-escapes what gitignore treats as a pattern (`*`, `?`, `[`, `\`), a leading `#`
    /// or `!`, and trailing spaces.
    static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            if "*?[\\".contains(character) { result.append("\\") }
            result.append(character)
        }
        if result.hasPrefix("#") || result.hasPrefix("!") { result = "\\" + result }
        if result.hasSuffix(" ") { result = String(result.dropLast()) + "\\ " }
        return result
    }
}

extension GitRepository {
    private var gitignoreURL: URL { root.appending(path: ".gitignore") }

    /// Adds `pattern` as a line at the end of the top-level `.gitignore` (made when missing).
    public func addIgnorePattern(_ pattern: String) throws -> IgnoreEdit {
        let previous = FileManager.default.contents(atPath: gitignoreURL.path(percentEncoded: false))
        var data = previous ?? Data()
        if let last = data.last, last != 0x0A { data.append(0x0A) }
        data.append(contentsOf: Array((pattern + "\n").utf8))
        try data.write(to: gitignoreURL, options: .atomic)
        return IgnoreEdit(pattern: pattern, previous: previous, written: data)
    }

    /// The top-level `.gitignore` as it is now (`nil` when there's none).
    public func ignoreFileContents() -> Data? {
        FileManager.default.contents(atPath: gitignoreURL.path(percentEncoded: false))
    }

    /// Puts `.gitignore` back the way it was before `edit`.
    public func restoreIgnoreFile(_ edit: IgnoreEdit) throws {
        if let previous = edit.previous {
            try previous.write(to: gitignoreURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: gitignoreURL.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: gitignoreURL)
        }
    }
}
