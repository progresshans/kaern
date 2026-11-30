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
    /// Untracked files that were deleted (their contents are in the stash's third parent).
    public var untracked: [String]
    public var paths: [String]
    /// Only the unstaged part was discarded ("Discard Unstaged Changes").
    public var keptStaged: Bool
}

extension GitRepository {
    /// Throws away the changes of `paths` after keeping a copy in the stash list (`message`).
    ///
    /// - Parameters:
    ///   - untracked: The paths among `paths` git doesn't track; they're deleted.
    ///   - keepingStaged: Only the unstaged changes go; what's staged stays.
    ///   - ignored: The untracked paths may be ignored ones: their contents are kept too.
    public func discard(paths: [String], untracked: [String], keepingStaged: Bool, message: String,
                        ignored: Bool = false) async throws -> DiscardRecord {
        let untrackedSet = Set(untracked)
        let tracked = paths.filter { !untrackedSet.contains($0) }
        let staged = keepingStaged || tracked.isEmpty ? Data() : try await patch(paths: tracked, staged: true)
        let unstaged = tracked.isEmpty ? Data() : try await patch(paths: tracked, staged: false)
        let stash = try await snapshotStash(paths: paths, message: message, includeUntracked: !untracked.isEmpty, includeIgnored: ignored)
        if !tracked.isEmpty {
            if keepingStaged {
                try await discardUnstaged(tracked)
            } else {
                try await discardAll(tracked)
            }
        }
        for path in untracked {
            try FileManager.default.removeItem(at: root.appending(path: path))
        }
        return DiscardRecord(stash: stash, staged: staged, unstaged: unstaged, untracked: untracked, paths: paths,
                             keptStaged: keepingStaged)
    }

    /// Puts discarded changes back and drops the stash entry Discard made.
    public func restore(_ record: DiscardRecord) async throws {
        let existing = record.untracked.filter {
            FileManager.default.fileExists(atPath: root.appending(path: $0).path(percentEncoded: false))
        }
        guard existing.isEmpty else {
            throw GitError(arguments: ["restore"], status: -1,
                           message: "\(existing[0]) exists again, so Kaern can't put the discarded copy back.")
        }
        if !record.staged.isEmpty {
            try await apply(patchData: record.staged, index: true)
        }
        if !record.unstaged.isEmpty {
            try await apply(patchData: record.unstaged)
        }
        if !record.untracked.isEmpty, let stash = record.stash {
            try await git(["restore", "--source=\(stash)^3", "--worktree", "--"] + record.untracked.map { ":(literal)" + $0 })
        }
        if let object = record.stash, let entry = await stash(withObject: object) {
            try await dropStash(entry)
        }
    }

    /// Discard again after ⌘Z (the same paths, as they are now).
    public func discardAgain(_ record: DiscardRecord, message: String) async throws -> DiscardRecord {
        try await discard(paths: record.paths, untracked: record.untracked, keepingStaged: record.keptStaged, message: message)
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
        let onDisk = Self.fileType(at: root.appending(path: path))
        let status = try await git(["status", "--porcelain=v2", "-z", "--untracked-files=all", "--", ":(literal)" + path])
        var record: DiscardRecord?
        if let entry = StatusParser.parse(status.stdout).entries.first(where: { $0.path == path }) {
            guard !entry.isConflicted else {
                throw GitError(arguments: ["restore"], status: -1, message: "\(path) has conflicts. Resolve them first.")
            }
            let paths = Array(Set([entry.path, entry.originalPath].compactMap { $0 })).sorted()
            record = try await discard(paths: paths, untracked: entry.isUntracked ? [entry.path] : [], keepingStaged: false,
                                       message: message)
        } else if onDisk != nil, try await git(["ls-files", "-z", "--", ":(literal)" + path]).stdout.isEmpty {
            // A file git doesn't track and status didn't list: an ignored one (a config taken out of the repository,
            // say). What's in it is the user's own, as an untracked file's is.
            record = try await discard(paths: [path], untracked: [path], keepingStaged: false, message: message, ignored: true)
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
    /// of the path's folders has to be goes too, tracked or not, without a word.
    private func obstacle(toWriting path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        var folder = ""
        for part in parts.dropLast() {
            folder += (folder.isEmpty ? "" : "/") + part
            // Not there: git makes the folders.
            guard let type = Self.fileType(at: root.appending(path: folder)) else { return nil }
            if type != .typeDirectory { return "\(folder) isn't a folder any more, and \(path) needs it to be one. Move it away first." }
        }
        return Self.fileType(at: root.appending(path: path)) == .typeDirectory ? "\(path) is a folder now. Move it away first." : nil
    }

    /// What is at `url` itself (a link isn't followed), `nil` when nothing is.
    private static func fileType(at url: URL) -> FileAttributeType? {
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
