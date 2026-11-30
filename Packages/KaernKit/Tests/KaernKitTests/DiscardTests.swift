import Foundation
import Testing
@testable import KaernKit

/// Discard keeps a copy in the stash list first, and ⌘Z puts everything back.
@Suite("Discard with a kept copy (integration)", .hangGuard)
struct DiscardTests {
    private func makeRepository() async throws -> GitRepository {
        let repository = try await TestRepositories.make()
        try repository.write("one\ntwo\nthree\n", to: "a.txt")
        try repository.write("x\n", to: "b.txt")
        try repository.write("keep\n", to: "c.txt")
        try await repository.commitAll("base")
        return repository
    }

    @Test func discardsTrackedAndUntrackedFilesAndRestoresThem() async throws {
        let repository = try await makeRepository()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\nTWO\nthree\n", to: "a.txt")            // unstaged
        try repository.write("y\n", to: "b.txt")
        try await repository.stage(["b.txt"])                              // staged
        try repository.write("draft\n", to: "notes/[draft].md")             // untracked, glob-like name
        try repository.write("other\n", to: "c.txt")                       // not discarded
        let before = try await repository.status()

        let record = try await repository.discard(paths: ["a.txt", "b.txt", "notes/[draft].md"], untracked: ["notes/[draft].md"],
                                                  keepingStaged: false, message: "Before discarding 3 files")
        #expect(record.stash != nil)
        #expect(repository.read("a.txt") == "one\ntwo\nthree\n")
        #expect(repository.read("b.txt") == "x\n")
        #expect(repository.read("notes/[draft].md") == nil)
        #expect(repository.read("c.txt") == "other\n")
        let stashes = try await repository.stashes()
        #expect(stashes.first?.message.hasSuffix("Before discarding 3 files") == true)
        let middle = try await repository.status()
        #expect(middle.entries.map(\.path) == ["c.txt"])

        try await repository.restore(record)
        let after = try await repository.status()
        #expect(after.entries == before.entries)
        #expect(repository.read("a.txt") == "one\nTWO\nthree\n")
        #expect(repository.read("notes/[draft].md") == "draft\n")
        // The copy Discard kept is dropped again.
        let left = try await repository.stashes()
        #expect(left.isEmpty)
    }

    @Test func discardUnstagedKeepsWhatIsStaged() async throws {
        let repository = try await makeRepository()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\ntwo\nthree\nfour\n", to: "a.txt")
        try await repository.stage(["a.txt"])
        try repository.write("ONE\ntwo\nthree\nfour\n", to: "a.txt")      // partially staged
        let before = try await repository.status()

        let record = try await repository.discard(paths: ["a.txt"], untracked: [], keepingStaged: true, message: "Before discarding a.txt")
        #expect(repository.read("a.txt") == "one\ntwo\nthree\nfour\n")
        let middle = try await repository.status()
        #expect(middle.entries.first?.stageState == .staged)

        try await repository.restore(record)
        #expect(repository.read("a.txt") == "ONE\ntwo\nthree\nfour\n")
        let after = try await repository.status()
        #expect(after.entries == before.entries)

        // Discard again after ⌘Z (redo).
        _ = try await repository.discardAgain(record, message: "Before discarding a.txt")
        #expect(repository.read("a.txt") == "one\ntwo\nthree\nfour\n")
    }

    @Test func refusesToRestoreOverANewFile() async throws {
        let repository = try await makeRepository()
        defer { TestRepositories.remove(repository) }
        try repository.write("draft\n", to: "new.txt")
        let record = try await repository.discard(paths: ["new.txt"], untracked: ["new.txt"], keepingStaged: false, message: "Before discarding new.txt")
        try repository.write("something else\n", to: "new.txt")
        await #expect(throws: GitError.self) {
            try await repository.restore(record)
        }
        #expect(repository.read("new.txt") == "something else\n")
    }
}

@Suite("Ignore", .hangGuard)
struct IgnoreTests {
    @Test func patternsForAPath() {
        let nested = IgnorePatterns(path: ".github/workflows/ci.yml")
        #expect(nested.file == ".github/workflows/ci.yml")
        #expect(nested.fileExtension == "*.yml")
        #expect(nested.folder == ".github/workflows/")
        let top = IgnorePatterns(path: "notes.txt")
        #expect(top.file == "/notes.txt")
        #expect(top.folder == nil)
        let folder = IgnorePatterns(path: "build/out.log")
        #expect(folder.folder == "/build/")
        let special = IgnorePatterns(path: "docs/[draft]*.md")
        #expect(special.file == "docs/\\[draft]\\*.md")
        #expect(IgnorePatterns(path: "Makefile").fileExtension == nil)
        #expect(IgnorePatterns(path: "#notes").file == "/\\#notes")
    }

    @Test func addsAPatternAndPutsTheFileBack() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("base\n", to: "a.txt")
        try await repository.commitAll("base")
        try repository.write("log\n", to: "build/out.log")
        try repository.write("note\n", to: "todo.txt")

        let first = try repository.addIgnorePattern("/build/")
        #expect(first.previous == nil)
        #expect(repository.read(".gitignore") == "/build/\n")
        var status = try await repository.status()
        #expect(Set(status.entries.map(\.path)) == [".gitignore", "todo.txt"])

        // Appends on a new line even when the file has no final newline.
        try Data("*.tmp".utf8).write(to: repository.root.appending(path: ".gitignore"))
        let second = try repository.addIgnorePattern("/todo.txt")
        #expect(repository.read(".gitignore") == "*.tmp\n/todo.txt\n")
        status = try await repository.status()
        #expect(status.entries.map(\.path).contains("todo.txt") == false)

        try repository.restoreIgnoreFile(second)
        #expect(repository.read(".gitignore") == "*.tmp")
        try repository.restoreIgnoreFile(first)
        #expect(repository.read(".gitignore") == nil)
    }
}

/// Restore Version: a file as a commit has it, unstaged, after keeping the file's own changes; ⌘Z puts it back.
@Suite("Restore a file's version (integration)", .hangGuard)
struct RestoreVersionTests {
    @Test func restoresAVersionUnstagedAndTakesItBack() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\n", to: "a.txt")
        let first = try await repository.commitAll("one")
        try repository.write("two\n", to: "a.txt")
        try await repository.commitAll("two")

        let restore = try await repository.restoreVersion(of: "a.txt", at: first, message: "Before restoring a.txt")
        #expect(restore.record == nil)
        #expect(repository.read("a.txt") == "one\n")
        let status = try await repository.status()
        #expect(status.entries.map { "\($0.indexStatus)\($0.worktreeStatus) \($0.path)" } == [".M a.txt"])

        try await repository.undoRestore(restore)
        #expect(repository.read("a.txt") == "two\n")
        #expect(try await repository.status().entries.isEmpty)
    }

    @Test func keepsTheFilesOwnChangesAndBringsThemBack() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\n", to: "a.txt")
        let first = try await repository.commitAll("one")
        try repository.write("two\n", to: "a.txt")
        try await repository.commitAll("two")
        try repository.write("staged\n", to: "a.txt")
        try await repository.stage(["a.txt"])
        try repository.write("local\n", to: "a.txt")

        let restore = try await repository.restoreVersion(of: "a.txt", at: first, message: "Before restoring a.txt")
        #expect(restore.record?.stash != nil)
        #expect(repository.read("a.txt") == "one\n")
        #expect(try await repository.git(["show", ":a.txt"]).text == "two\n")
        #expect(try await repository.stashes().first?.message.hasSuffix("Before restoring a.txt") == true)

        try await repository.undoRestore(restore)
        #expect(repository.read("a.txt") == "local\n")
        #expect(try await repository.git(["show", ":a.txt"]).text == "staged\n")
        #expect(try await repository.stashes().isEmpty)
    }

    @Test func bringsBackAFileHeadDeletedAndRefusesOnceItChanged() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("keep\n", to: "k.txt")
        try repository.write("gee\n", to: "g.txt")
        let first = try await repository.commitAll("add g")
        try await repository.git(["rm", "-q", "g.txt"])
        try await repository.commit(message: "remove g", amend: false)

        let restore = try await repository.restoreVersion(of: "g.txt", at: first, message: "Before restoring g.txt")
        #expect(repository.read("g.txt") == "gee\n")
        #expect(try await repository.status().entries.map(\.isUntracked) == [true])
        try repository.write("edited\n", to: "g.txt")
        await #expect(throws: GitError.self) { try await repository.undoRestore(restore) }
        try repository.write("gee\n", to: "g.txt")
        try await repository.undoRestore(restore)
        #expect(repository.read("g.txt") == nil)
        #expect(try await repository.status().entries.isEmpty)

        await #expect(throws: GitError.self) { _ = try await repository.restoreVersion(of: "missing.txt", at: first, message: "x") }
    }

    /// A file git once tracked and now ignores (a config taken out of the repository) can be there with contents of
    /// its own. `git status` doesn't list ignored files, so it has to be looked for: its contents are kept like any
    /// file's changes, and ⌘Z brings them back.
    @Test func keepsAnIgnoredFileThatIsInTheWay() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("shared settings\n", to: "config.local")
        let first = try await repository.commitAll("add the config")
        try await repository.git(["rm", "-q", "--cached", "config.local"])
        try repository.write("config.local\n", to: ".gitignore")
        try await repository.commitAll("the config is everyone's own")
        try repository.write("my own settings\n", to: "config.local")
        #expect(try await repository.status().entries.isEmpty)

        let restore = try await repository.restoreVersion(of: "config.local", at: first, message: "Before restoring config.local")
        #expect(repository.read("config.local") == "shared settings\n")
        #expect(restore.record?.stash != nil)
        #expect(try await repository.stashes().first?.message.hasSuffix("Before restoring config.local") == true)

        try await repository.undoRestore(restore)
        #expect(repository.read("config.local") == "my own settings\n")
        #expect(try await repository.stashes().isEmpty)
        #expect(try await repository.status().entries.isEmpty)
    }

    /// Where the file was, there is a folder now, with files git doesn't list one by one at that path: git would
    /// put the file there and take the folder and all in it away. Kaern leaves it.
    @Test func leavesAFolderThatIsInTheWay() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\n", to: "data")
        let first = try await repository.commitAll("data is a file")
        try await repository.git(["rm", "-q", "data"])
        try await repository.commit(message: "no data", amend: false)
        try FileManager.default.createDirectory(at: repository.root.appending(path: "data"), withIntermediateDirectories: true)
        try repository.write("my notes\n", to: "data/notes.txt")

        await #expect(throws: GitError.self) { _ = try await repository.restoreVersion(of: "data", at: first, message: "x") }
        #expect(repository.read("data/notes.txt") == "my notes\n")
        #expect(try await repository.stashes().isEmpty)
    }

    /// The same for the folders the file was in: a file of that name now, or a link, would go for the folder.
    @Test func leavesAFileOrALinkWhereItsFolderWas() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\n", to: "docs/guide/a.md")
        let first = try await repository.commitAll("a guide")
        try await repository.git(["rm", "-rq", "docs"])
        try await repository.commit(message: "no docs", amend: false)

        try repository.write("my own file\n", to: "docs")
        await #expect(throws: GitError.self) { _ = try await repository.restoreVersion(of: "docs/guide/a.md", at: first, message: "x") }
        #expect(repository.read("docs") == "my own file\n")

        let docs = repository.root.appending(path: "docs").path(percentEncoded: false)
        try FileManager.default.removeItem(atPath: docs)
        try FileManager.default.createDirectory(atPath: docs, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: docs + "/guide", withDestinationPath: "elsewhere")
        await #expect(throws: GitError.self) { _ = try await repository.restoreVersion(of: "docs/guide/a.md", at: first, message: "x") }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: docs + "/guide") == "elsewhere")

        // With the folders as folders, or not there at all, it goes through.
        try FileManager.default.removeItem(atPath: docs)
        _ = try await repository.restoreVersion(of: "docs/guide/a.md", at: first, message: "x")
        #expect(repository.read("docs/guide/a.md") == "one\n")
    }

    /// A symbolic link's blob is where it points, not what is there: ⌘Z still knows the link it restored, a link
    /// that points nowhere too.
    @Test func takesBackARestoredSymbolicLink() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("the target\n", to: "target.txt")
        try FileManager.default.createSymbolicLink(atPath: repository.root.appending(path: "link").path(percentEncoded: false),
                                                   withDestinationPath: "target.txt")
        try FileManager.default.createSymbolicLink(atPath: repository.root.appending(path: "nowhere").path(percentEncoded: false),
                                                   withDestinationPath: "missing.txt")
        let first = try await repository.commitAll("links")
        try await repository.git(["rm", "-q", "link", "nowhere"])
        try await repository.commit(message: "no links", amend: false)

        for name in ["link", "nowhere"] {
            let restore = try await repository.restoreVersion(of: name, at: first, message: "Before restoring \(name)")
            let path = repository.root.appending(path: name).path(percentEncoded: false)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: path) == (name == "link" ? "target.txt" : "missing.txt"))
            try await repository.undoRestore(restore)
            #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == nil)
        }
        #expect(try await repository.status().entries.isEmpty)
    }
}
