import Foundation
import Synchronization
import Testing
@testable import KaernKit

/// Runs real git commands against throwaway repositories in the temporary directory.
@Suite("Repository (integration)", .hangGuard)
struct RepositoryTests {
    /// Isolated from the user's global config (signing, hooks, aliases) so results are predictable.
    static let runner = GitRunner(extraEnvironment: [
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "Kaern Tests",
        "GIT_AUTHOR_EMAIL": "tests@kaern.invalid",
        "GIT_COMMITTER_NAME": "Kaern Tests",
        "GIT_COMMITTER_EMAIL": "tests@kaern.invalid",
    ])

    private func makeRepository() async throws -> GitRepository {
        let url = FileManager.default.temporaryDirectory.appending(path: "kaern-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return try await GitRepository.initialize(at: url, defaultBranch: "main", runner: Self.runner)
    }

    private func write(_ text: String, to path: String, in repository: GitRepository) throws {
        let url = repository.root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func cleanUp(_ repository: GitRepository) {
        try? FileManager.default.removeItem(at: repository.root)
    }

    @Test func emptyRepositoryHasUnbornHead() async throws {
        let repository = try await makeRepository()
        defer { cleanUp(repository) }
        let status = try await repository.status()
        #expect(status.head == .unborn("main"))
        #expect(status.isClean)
        let refs = try await repository.refs()
        #expect(refs.refs.isEmpty)
    }

    @Test func stageCommitBranchAndLog() async throws {
        let repository = try await makeRepository()
        defer { cleanUp(repository) }

        try write("one\ntwo\nthree\n", to: "notes.txt", in: repository)
        try write("print(1)\n", to: "Sources/App.swift", in: repository)
        var status = try await repository.status()
        #expect(status.entries.map(\.path).sorted() == ["Sources/App.swift", "notes.txt"])
        let allUntracked = status.entries.allSatisfy { $0.isUntracked }
        #expect(allUntracked)

        let stats = await repository.workingTreeLineStats(untracked: status.entries.map(\.path))
        #expect(stats["notes.txt"] == LineStat(additions: 3, deletions: 0))

        try await repository.stageAll()
        try await repository.commit(message: "Initial commit\n\nWith a body.", amend: false)
        status = try await repository.status()
        #expect(status.isClean)
        #expect(status.head == .branch("main"))

        try await repository.createBranch("feature/x", startPoint: nil, checkout: true)
        try write("one\ntwo\nthree\nfour\n", to: "notes.txt", in: repository)
        try await repository.stage(["notes.txt"])
        try await repository.commit(message: "Add four", amend: false)
        try await repository.switchBranch("main")
        try write("print(2)\n", to: "Sources/App.swift", in: repository)
        try await repository.stageAll()
        try await repository.commit(message: "Change app", amend: false)

        let refs = try await repository.refs()
        #expect(refs.localBranches.map(\.name).sorted() == ["feature/x", "main"])
        #expect(refs.headBranch?.name == "main")

        let commits = try await repository.log(skip: 0, limit: 100, includeHEAD: true)
        #expect(commits.count == 3)
        #expect(Set(commits.prefix(2).map(\.subject)) == ["Add four", "Change app"])
        #expect(commits.last?.subject == "Initial commit")

        let details = try await repository.commitDetails(try #require(commits.last).id)
        #expect(details.body == "With a body.")
        #expect(details.commit.author.name == "Kaern Tests")

        let root = try #require(commits.last)
        let rootFiles = try await repository.changedFiles(in: root)
        #expect(rootFiles.map(\.path).sorted() == ["Sources/App.swift", "notes.txt"])
        let allAdded = rootFiles.allSatisfy { $0.kind == .added }
        #expect(allAdded)

        let feature = try #require(commits.first { $0.subject == "Add four" })
        let files = try await repository.changedFiles(in: feature)
        #expect(files == [FileChange(path: "notes.txt", kind: .modified, stat: LineStat(additions: 1, deletions: 0))])
        let diff = try await repository.diff(of: files[0], in: feature)
        #expect(diff.hunks.count == 1)
        #expect(diff.additions == 1)

        var graph = CommitGraphBuilder()
        graph.appendWorkingCopy(head: status.headID)
        graph.append(commits)
        #expect(graph.rows.count == 4)
        let count = try await repository.commitCount()
        #expect(count == 2)
    }

    /// A file whose name is also a pattern (`notes[1].txt` matches `notes1.txt`, `*.md` matches every Markdown file)
    /// is that one file to every command that takes paths.
    @Test func takesPathsLiterally() async throws {
        let repository = try await makeRepository()
        defer { cleanUp(repository) }
        let names = ["notes[1].txt", "notes1.txt", "*.md", "a.md"]
        for name in names { try write("one\n", to: name, in: repository) }
        try await repository.stageAll()
        try await repository.commit(message: "Files", amend: false)
        for name in names { try write("one\ntwo\n", to: name, in: repository) }

        func staged() async throws -> [String] {
            try await repository.status().entries.filter(\.hasStagedChanges).map(\.path).sorted()
        }
        func changed() async throws -> [String] {
            try await repository.status().entries.map(\.path).sorted()
        }

        try await repository.stage(["notes[1].txt"])
        #expect(try await staged() == ["notes[1].txt"])
        try await repository.stage(["*.md"])
        #expect(try await staged() == ["*.md", "notes[1].txt"])
        try await repository.unstage(["*.md"], hasHead: true)
        #expect(try await staged() == ["notes[1].txt"])
        try await repository.unstage(["notes[1].txt"], hasHead: true)
        #expect(try await staged().isEmpty)

        let patch = String(decoding: try await repository.patch(paths: ["*.md"], staged: false), as: UTF8.self)
        #expect(patch.contains("a/*.md"))
        #expect(!patch.contains("a/a.md"))

        let one = try await repository.workingDiff(paths: ["notes[1].txt"], staged: false)
        #expect(one?.path == "notes[1].txt")

        // A folder still stands for what is in it.
        try write("x\n", to: "new [1]/one.txt", in: repository)
        try await repository.stage(["new [1]/"])
        #expect(try await staged() == ["new [1]/one.txt"])
        try await repository.unstage(["new [1]/"], hasHead: true)
        try FileManager.default.removeItem(at: repository.root.appending(path: "new [1]"))

        try await repository.discardUnstaged(["notes[1].txt"])
        #expect(try await changed() == ["*.md", "a.md", "notes1.txt"])
        try await repository.discardAll(["*.md"])
        #expect(try await changed() == ["a.md", "notes1.txt"])
    }

    @Test func stagesAndUnstagesSingleLines() async throws {
        let repository = try await makeRepository()
        defer { cleanUp(repository) }
        let original = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try write(original, to: "file.txt", in: repository)
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)

        var lines = (1...20).map { "line \($0)" }
        lines[1] = "line 2 changed"
        lines[17] = "line 18 changed"
        try write(lines.joined(separator: "\n") + "\n", to: "file.txt", in: repository)

        let unstaged = try #require(try await repository.workingDiff(path: "file.txt", staged: false))
        #expect(unstaged.hunks.count == 2)
        #expect(unstaged.supportsPartialPatches)

        // Stage only the first hunk.
        try await repository.apply(patch: try #require(unstaged.patch(hunk: 0)), cached: true, reverse: false)
        var status = try await repository.status()
        #expect(status.entries.first?.stageState == .partial)
        let staged = try #require(try await repository.workingDiff(path: "file.txt", staged: true))
        #expect(staged.hunks.count == 1)
        #expect(staged.hunks[0].lines.contains { $0.text == "line 2 changed" })

        // Unstage just the added line of that hunk: the index goes back to HEAD.
        let added = try #require(staged.hunks[0].lines.first { $0.kind == .addition })
        let deleted = try #require(staged.hunks[0].lines.first { $0.kind == .deletion })
        let reverse = try #require(staged.patch(hunk: 0, selectedLines: [added.id, deleted.id], reverse: true))
        try await repository.apply(patch: reverse, cached: true, reverse: true)
        status = try await repository.status()
        #expect(status.entries.first?.stageState == .unstaged)

        // Discard the second hunk from the working tree.
        let current = try #require(try await repository.workingDiff(path: "file.txt", staged: false))
        try await repository.apply(patch: try #require(current.patch(hunk: 1)), cached: false, reverse: true)
        let remaining = try #require(try await repository.workingDiff(path: "file.txt", staged: false))
        #expect(remaining.hunks.count == 1)
        #expect(remaining.hunks[0].lines.contains { $0.text == "line 2 changed" })
    }

    @Test func stashRoundTrip() async throws {
        let repository = try await makeRepository()
        defer { cleanUp(repository) }
        try write("a\n", to: "a.txt", in: repository)
        try await repository.stageAll()
        try await repository.commit(message: "Base", amend: false)

        try write("b\n", to: "b.txt", in: repository)
        try await repository.stash(message: "release notes draft", includeUntracked: true)
        let afterStash = try await repository.status()
        #expect(afterStash.isClean)
        #expect(afterStash.stashCount == 1)
        let stashes = try await repository.stashes()
        #expect(stashes.count == 1)
        #expect(stashes[0].message == "On main: release notes draft")

        try await repository.applyStash(stashes[0], pop: true)
        let remaining = try await repository.stashes()
        #expect(remaining.isEmpty)
        let afterPop = try await repository.status()
        #expect(afterPop.entries.map(\.path) == ["b.txt"])
    }

    @Test func clonesAndReportsProgress() async throws {
        let source = try await makeRepository()
        defer { cleanUp(source) }
        try write("hello\n", to: "a.txt", in: source)
        try await source.stageAll()
        try await source.commit(message: "Base", amend: false)

        let destination = FileManager.default.temporaryDirectory.appending(path: "kaern-clone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: destination) }
        let lines = LockedLines()
        let clone = try await GitRepository.clone(source.root.path(percentEncoded: false), to: destination, runner: Self.runner) { line in
            lines.append(line)
        }
        let status = try await clone.status()
        #expect(status.head == .branch("main"))
        #expect(status.upstream == "origin/main")
        let remotes = try await clone.remotes()
        #expect(remotes == ["origin"])
        #expect(lines.count > 0)
    }

    @Test func classifiesFileSystemEvents() async throws {
        let repository = try await makeRepository()
        defer { cleanUp(repository) }
        func git(_ path: String) -> String { repository.gitDirectory.appending(path: path).path(percentEncoded: false) }
        func work(_ path: String) -> String { repository.root.appending(path: path).path(percentEncoded: false) }
        #expect(repository.classify([work("Sources/App.swift")]) == .workTree)
        #expect(repository.classify([git("index")]) == .index)
        #expect(repository.classify([git("refs/heads/main"), git("objects/ab/cdef")]) == .refs)
        #expect(repository.classify([git("index.lock"), git("logs/HEAD")]) == [])
        #expect(repository.workTreePaths([work("Sources/App.swift"), git("index"), git("objects/ab/cdef")]) == [work("Sources/App.swift")])
    }

    /// A linked working tree has its HEAD and index in a git directory of its own and its branches
    /// in the one it shares: a branch moved there (a commit made in Terminal) is a change of refs,
    /// and nothing else in the shared directory is this working tree's.
    @Test func classifiesALinkedWorktreesSharedFiles() async throws {
        let (repository, folder) = try await Phase6ReviewTests.repositoryWithWorktree()
        defer {
            TestRepositories.remove(repository)
            try? FileManager.default.removeItem(at: folder)
        }
        let worktree = try await repository.linkedWorktree(at: folder.path(percentEncoded: false))
        func shared(_ path: String) -> String { repository.gitDirectory.appending(path: path).path(percentEncoded: false) }
        func own(_ path: String) -> String { worktree.gitDirectory.appending(path: path).path(percentEncoded: false) }
        let file = worktree.root.appending(path: "a.txt").path(percentEncoded: false)
        #expect(worktree.classify([shared("refs/heads/hotfix")]) == .refs)
        #expect(worktree.classify([shared("packed-refs")]) == .refs)
        #expect(worktree.classify([shared("index"), shared("HEAD"), shared("objects/ab/cdef"), shared("refs/heads/hotfix.lock")]) == [])
        #expect(worktree.classify([own("index")]) == .index)
        #expect(worktree.classify([own("HEAD")]) == .refs)
        #expect(worktree.classify([file]) == .workTree)
        #expect(worktree.workTreePaths([shared("refs/heads/hotfix"), own("index"), file]) == [file])
    }

    @Test func rejectsFoldersThatArentRepositories() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "kaern-not-a-repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        // Phase 5: a plain folder opens as a tab that offers Create Repository Here.
        await #expect(throws: NotARepositoryError.self) {
            _ = try await GitRepository.open(url, runner: Self.runner)
        }
    }
}


/// Collects progress lines from git's standard error.
final class LockedLines: Sendable {
    private let lines = Mutex<[String]>([])
    func append(_ line: String) { lines.withLock { $0.append(line) } }
    var count: Int { lines.withLock { $0.count } }
}

/// Git and its hooks find programs on the login shell's PATH once the app has it, as in Terminal.
@Suite("The login shell's PATH (integration)", .hangGuard)
struct SearchPathTests {
    @Test func aHookFindsAProgramOnlyTheLoginShellHas() async throws {
        let tools = FileManager.default.temporaryDirectory.appending(path: "kaern-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tools) }
        let tool = tools.appending(path: "kaern-hook-tool")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path(percentEncoded: false))

        let searchPath = GitSearchPath()
        var runner = RepositoryTests.runner
        runner.searchPath = searchPath
        let url = FileManager.default.temporaryDirectory.appending(path: "kaern-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let repository = try await GitRepository.initialize(at: url, defaultBranch: "main", runner: runner)
        defer { TestRepositories.remove(repository) }
        try repository.write("#!/bin/sh\nkaern-hook-tool\n", to: ".git/hooks/pre-commit")
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: url.appending(path: ".git/hooks/pre-commit").path(percentEncoded: false))
        try repository.write("a\n", to: "a.txt")
        try await repository.stageAll()

        // Kaern's own PATH: the hook can't find the tool.
        await #expect(throws: GitError.self) { try await repository.commit(message: "first", amend: false) }

        // While the app reads the login shell's PATH, a commit waits for it, then the hook finds the tool.
        searchPath.expect()
        let answer = Task {
            try await Task.sleep(for: .milliseconds(300))
            searchPath.provide(tools.path(percentEncoded: false) + ":/usr/bin:/bin")
        }
        try await repository.commit(message: "first", amend: false)
        try await answer.value
        #expect(try await repository.git(["log", "-1", "--format=%s"]).text.trimmingCharacters(in: .whitespacesAndNewlines) == "first")

        // A command that runs no hook doesn't wait; the folders come first in its PATH, Kaern's after.
        let merged = GitSearchPath.merged(["/a", "/b"], before: "/b:/c::/a")
        #expect(merged == "/a:/b:/c")
    }

    /// Reading a repository waits for nothing: its worktrees are listed on every first load, while the app may
    /// still be reading the login shell's PATH.
    @Test func onlyCommandsThatStartHooksWait() async throws {
        #expect(GitSearchPath.waits(for: ["commit", "-m", "x"]))
        #expect(GitSearchPath.waits(for: ["-c", "core.hooksPath=/dev/null", "switch", "main"]))
        #expect(GitSearchPath.waits(for: ["worktree", "add", "--detach", "/tmp/a", "HEAD"]))
        #expect(!GitSearchPath.waits(for: ["worktree", "list", "--porcelain"]))
        #expect(!GitSearchPath.waits(for: ["worktree", "remove", "/tmp/a"]))
        #expect(!GitSearchPath.waits(for: ["status", "--porcelain=v2"]))
        #expect(!GitSearchPath.waits(for: ["log", "--format=%H", "worktree"]))
        #expect(!GitSearchPath.waits(for: []))

        // The login shell hasn't answered: a repository's worktrees are listed all the same.
        let searchPath = GitSearchPath()
        searchPath.expect()
        var runner = RepositoryTests.runner
        runner.searchPath = searchPath
        let url = FileManager.default.temporaryDirectory.appending(path: "kaern-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let repository = try await GitRepository.initialize(at: url, defaultBranch: "main", runner: runner)
        defer { TestRepositories.remove(repository) }
        #expect(await repository.worktrees().count == 1)
        searchPath.provide(nil)
    }

    @Test func nothingChangesWhenTheLoginShellCantBeRead() async throws {
        let searchPath = GitSearchPath()
        searchPath.expect()
        searchPath.provide(nil)
        #expect(await searchPath.folders(waiting: true) == nil)
        #expect(searchPath.applied(to: ["PATH": "/usr/bin"]) == ["PATH": "/usr/bin"])
    }
}
