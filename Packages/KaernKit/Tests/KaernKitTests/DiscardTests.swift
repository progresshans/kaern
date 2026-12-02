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

        let record = try await repository.discard(paths: ["a.txt", "b.txt", "notes/[draft].md"], keepingStaged: false,
                                                  message: "Before discarding 3 files")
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

        let record = try await repository.discard(paths: ["a.txt"], keepingStaged: true, message: "Before discarding a.txt")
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
        let record = try await repository.discard(paths: ["new.txt"], keepingStaged: false, message: "Before discarding new.txt")
        try repository.write("something else\n", to: "new.txt")
        await #expect(throws: GitError.self) {
            try await repository.restore(record)
        }
        #expect(repository.read("new.txt") == "something else\n")
    }
}

/// What is at a path isn't always what git's list says of it. Discard puts HEAD's files back with `git restore`,
/// which writes over whatever is there, so whatever it would take has to be in the copy first, or stay.
@Suite("Discard, and what else is at a file's place (integration)", .hangGuard)
struct DiscardInTheWayTests {
    /// `git rm --cached` takes a file out of the index and leaves it on disk, a file of its own from then on: git
    /// lists the path a second time as untracked, or only the deletion when the file is ignored. Discarding the
    /// deletion puts HEAD's file there, so the one on disk goes in the copy, and ⌘Z brings it back.
    @Test(arguments: [false, true]) func keepsTheFileAStagedDeletionLeftOnDisk(ignored: Bool) async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("shared settings\n", to: "config.local")
        try await repository.commitAll("add the config")
        if ignored {
            try repository.write("config.local\n", to: ".gitignore")
            try await repository.commitAll("the config is everyone's own")
        }
        try await repository.git(["rm", "-q", "--cached", "config.local"])
        try repository.write("my own settings\n", to: "config.local")
        let before = try await repository.status()
        #expect(before.entries.map(\.isUntracked) == (ignored ? [false] : [false, true]))

        let record = try await repository.discard(paths: ["config.local"], keepingStaged: false,
                                                  message: "Before discarding config.local")
        #expect(repository.read("config.local") == "shared settings\n")
        #expect(try await repository.status().entries.isEmpty)

        try await repository.restore(record)
        #expect(repository.read("config.local") == "my own settings\n")
        #expect(try await repository.status().entries == before.entries)
        #expect(try await repository.stashes().isEmpty)

        // ⇧⌘Z and ⌘Z once more.
        let again = try await repository.discardAgain(record, message: "Before discarding config.local")
        #expect(repository.read("config.local") == "shared settings\n")
        try await repository.restore(again)
        #expect(repository.read("config.local") == "my own settings\n")
        #expect(try await repository.status().entries == before.entries)
    }

    /// The copy in Stashes shows the path once, as a change to HEAD's file, and `git stash apply` reads it.
    @Test func theCopyOfSuchAFileAppliesByHand() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("shared settings\n", to: "config.local")
        try await repository.commitAll("add the config")
        try await repository.git(["rm", "-q", "--cached", "config.local"])
        try repository.write("my own settings\n", to: "config.local")

        let record = try await repository.discard(paths: ["config.local"], keepingStaged: false,
                                                  message: "Before discarding config.local")
        let stash = try #require(record.stash)
        #expect(try await repository.git(["stash", "show", "--include-untracked", "--name-only", stash]).text == "config.local\n")
        try await repository.git(["stash", "apply", "--index", stash])
        #expect(repository.read("config.local") == "my own settings\n")
        #expect(try await repository.git(["ls-files", "--", "config.local"]).text.isEmpty)
    }

    /// HEAD's file is at the path after Discard. Once it has changed, ⌘Z leaves it and the copy stays in Stashes.
    @Test func undoLeavesAChangedFileAtTheStagedDeletionsPath() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("shared settings\n", to: "config.local")
        try await repository.commitAll("add the config")
        try await repository.git(["rm", "-q", "--cached", "config.local"])
        try repository.write("my own settings\n", to: "config.local")

        let record = try await repository.discard(paths: ["config.local"], keepingStaged: false, message: "x")
        try repository.write("edited since\n", to: "config.local")
        await #expect(throws: GitError.self) { try await repository.restore(record) }
        #expect(repository.read("config.local") == "edited since\n")
        #expect(try await repository.stashes().count == 1)
    }

    /// On a disk that doesn't tell `Config` from `config`, the file left there can have another case by now. It is
    /// the same file to the disk, so HEAD's file goes over it all the same.
    @Test func keepsTheFileLeftOnDiskUnderAnotherCase() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("shared settings\n", to: "Config.local")
        try await repository.commitAll("add the config")
        try await repository.git(["rm", "-q", "--cached", "Config.local"])
        let folder = repository.root.path(percentEncoded: false)
        try FileManager.default.moveItem(atPath: folder + "/Config.local", toPath: folder + "/config.tmp")
        try FileManager.default.moveItem(atPath: folder + "/config.tmp", toPath: folder + "/config.local")
        try repository.write("my own settings\n", to: "config.local")
        // A disk that tells the two names apart has no file at the staged deletion's path: nothing to keep.
        guard repository.read("Config.local") != nil else { return }

        let record = try await repository.discard(paths: ["Config.local"], keepingStaged: false, message: "x")
        #expect(repository.read("Config.local") == "shared settings\n")
        try await repository.restore(record)
        #expect(repository.read("config.local") == "my own settings\n")
        #expect(try await repository.git(["ls-files", "--", "Config.local"]).text.isEmpty)
    }

    /// Names git would read as patterns or as its own notation are names here, and a link is kept as a link.
    @Test func keepsFilesWithNamesGitReadsAsPatterns() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        let names = ["notes/[draft].md", ":odd", "notes/*.md"]
        for name in names { try repository.write("shared \(name)\n", to: name) }
        try repository.write("shared d\n", to: "notes/d.md")
        try repository.write("the target\n", to: "target.txt")
        try await repository.commitAll("base")
        try await repository.git(["rm", "-q", "--cached", "--"] + names.map { ":(literal)" + $0 })
        for name in names.dropLast() { try repository.write("my own \(name)\n", to: name) }
        let link = repository.root.appending(path: "notes/*.md").path(percentEncoded: false)
        try FileManager.default.removeItem(atPath: link)
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "../target.txt")
        try repository.write("d, edited\n", to: "notes/d.md")                 // matches both patterns; not discarded
        let before = try await repository.status()

        let record = try await repository.discard(paths: names, keepingStaged: false, message: "x")
        for name in names { #expect(repository.read(name) == "shared \(name)\n") }
        #expect(repository.read("notes/d.md") == "d, edited\n")
        #expect(try await repository.status().entries.map(\.path) == ["notes/d.md"])

        try await repository.restore(record)
        for name in names.dropLast() { #expect(repository.read(name) == "my own \(name)\n") }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == "../target.txt")
        #expect(repository.read("target.txt") == "the target\n")
        #expect(try await repository.status().entries == before.entries)
    }

    /// Discard Unstaged Changes there: the deletion stays staged, and the file on disk is the unstaged part.
    @Test func discardUnstagedTakesOnlyTheFileOnDisk() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("shared settings\n", to: "config.local")
        try await repository.commitAll("add the config")
        try await repository.git(["rm", "-q", "--cached", "config.local"])
        try repository.write("my own settings\n", to: "config.local")
        let before = try await repository.status()

        let record = try await repository.discard(paths: ["config.local"], keepingStaged: true,
                                                  message: "Before discarding config.local")
        #expect(repository.read("config.local") == nil)
        #expect(try await repository.status().entries.map { "\($0.indexStatus)\($0.worktreeStatus)" } == ["D."])

        try await repository.restore(record)
        #expect(repository.read("config.local") == "my own settings\n")
        #expect(try await repository.status().entries == before.entries)
        #expect(try await repository.stashes().isEmpty)
    }

    /// A staged rename takes the file from its old name too. A new file put there is one of those files.
    @Test func keepsANewFileAtARenamedFilesOldName() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("the old file\n", to: "old.txt")
        try await repository.commitAll("base")
        try await repository.git(["mv", "old.txt", "new.txt"])
        try repository.write("a new file at the old name\n", to: "old.txt")
        let before = try await repository.status()

        let record = try await repository.discard(paths: ["new.txt", "old.txt"], keepingStaged: false,
                                                  message: "Before discarding new.txt")
        #expect(repository.read("old.txt") == "the old file\n")
        #expect(repository.read("new.txt") == nil)
        #expect(try await repository.status().entries.isEmpty)

        try await repository.restore(record)
        #expect(repository.read("old.txt") == "a new file at the old name\n")
        #expect(repository.read("new.txt") == "the old file\n")
        #expect(try await repository.status().entries == before.entries)
    }

    /// Where a deleted file was there is a folder now, with files of its own: git would take the folder and all
    /// in it away for the file. Discard leaves it, and goes through once those files are discarded themselves.
    @Test func leavesAFolderWhereADeletedFileWas() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\n", to: "data")
        try await repository.commitAll("data is a file")
        try FileManager.default.removeItem(at: repository.root.appending(path: "data"))
        try repository.write("my notes\n", to: "data/notes.txt")
        let before = try await repository.status()

        for keepingStaged in [false, true] {
            await #expect(throws: GitError.self) {
                _ = try await repository.discard(paths: ["data"], keepingStaged: keepingStaged, message: "x")
            }
            #expect(repository.read("data/notes.txt") == "my notes\n")
        }
        await #expect(throws: GitError.self) {
            _ = try await repository.discard(paths: ["data", "data/notes.txt"], keepingStaged: false, message: "x")
        }
        #expect(repository.read("data/notes.txt") == "my notes\n")
        #expect(try await repository.stashes().isEmpty)

        let notes = try await repository.discard(paths: ["data/notes.txt"], keepingStaged: false, message: "x")
        let file = try await repository.discard(paths: ["data"], keepingStaged: false, message: "x")
        #expect(repository.read("data") == "one\n")
        try await repository.restore(file)
        try await repository.restore(notes)
        #expect(repository.read("data/notes.txt") == "my notes\n")
        #expect(try await repository.status().entries == before.entries)
    }

    /// The same for the folders a deleted file was in: a file of that name now would go for the folder.
    @Test func leavesAFileWhereADeletedFilesFolderWas() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("the guide\n", to: "docs/guide/a.md")
        try await repository.commitAll("a guide")
        try FileManager.default.removeItem(at: repository.root.appending(path: "docs"))
        try repository.write("my own file\n", to: "docs")

        await #expect(throws: GitError.self) {
            _ = try await repository.discard(paths: ["docs/guide/a.md"], keepingStaged: false, message: "x")
        }
        #expect(repository.read("docs") == "my own file\n")
        await #expect(throws: GitError.self) {
            _ = try await repository.discard(paths: ["docs", "docs/guide/a.md"], keepingStaged: false, message: "x")
        }
        #expect(repository.read("docs") == "my own file\n")
        #expect(try await repository.stashes().isEmpty)
    }

    /// A file that became a folder, all of it staged, is in the patches whole: nothing is in the way there.
    @Test func discardsAFileThatBecameAFolderOfTrackedFiles() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("one\n", to: "a")
        try await repository.commitAll("a is a file")
        try await repository.git(["rm", "-q", "a"])
        try repository.write("inside\n", to: "a/b.txt")
        try await repository.stage(["a/b.txt"])
        try repository.write("inside, edited\n", to: "a/b.txt")
        let before = try await repository.status()

        let record = try await repository.discard(paths: ["a", "a/b.txt"], keepingStaged: false, message: "x")
        #expect(repository.read("a") == "one\n")
        #expect(try await repository.status().entries.isEmpty)

        try await repository.restore(record)
        #expect(repository.read("a/b.txt") == "inside, edited\n")
        #expect(try await repository.status().entries == before.entries)
    }

    /// And the other way round: a folder of tracked files that became one file.
    @Test func discardsAFolderThatBecameATrackedFile() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("inside\n", to: "a/b.txt")
        try await repository.commitAll("a is a folder")
        try await repository.git(["rm", "-q", "a/b.txt"])
        try repository.write("one\n", to: "a")
        try await repository.stage(["a"])
        try repository.write("one, edited\n", to: "a")
        let before = try await repository.status()

        let record = try await repository.discard(paths: ["a", "a/b.txt"], keepingStaged: false, message: "x")
        #expect(repository.read("a/b.txt") == "inside\n")
        #expect(try await repository.status().entries.isEmpty)

        try await repository.restore(record)
        #expect(repository.read("a") == "one, edited\n")
        #expect(try await repository.status().entries == before.entries)
    }

    /// Without a commit git has nothing to make a stash from, so there is no copy: nothing is thrown away then.
    @Test func discardsNothingItCannotKeepACopyOf() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a draft\n", to: "draft.txt")

        await #expect(throws: GitError.self) {
            _ = try await repository.discard(paths: ["draft.txt"], keepingStaged: false, message: "x")
        }
        #expect(repository.read("draft.txt") == "a draft\n")
    }

    /// ⌘Z puts a discarded untracked file back with `git restore` too: a file where its folder was stays.
    @Test func undoLeavesAFileWhereTheDiscardedFilesFolderWas() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("base\n", to: "a.txt")
        try await repository.commitAll("base")
        try repository.write("a draft\n", to: "notes/draft.md")
        let record = try await repository.discard(paths: ["notes/draft.md"], keepingStaged: false, message: "x")
        try FileManager.default.removeItem(at: repository.root.appending(path: "notes"))
        try repository.write("something else\n", to: "notes")

        await #expect(throws: GitError.self) { try await repository.restore(record) }
        #expect(repository.read("notes") == "something else\n")
        #expect(try await repository.stashes().count == 1)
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

    /// `git rm --cached` leaves the file on disk, a file of its own by then, next to the staged deletion (listed a
    /// second time as untracked, or not at all when it's ignored). Its contents are kept, and ⌘Z brings them back.
    @Test(arguments: [false, true]) func keepsTheFileAStagedDeletionLeftOnDisk(ignored: Bool) async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("shared settings\n", to: "config.local")
        let first = try await repository.commitAll("add the config")
        try repository.write("shared settings, newer\n", to: "config.local")
        if ignored { try repository.write("config.local\n", to: ".gitignore") }
        try await repository.git(["add", "-f", "config.local"])
        try await repository.commitAll("newer settings")
        try await repository.git(["rm", "-q", "--cached", "config.local"])
        try repository.write("my own settings\n", to: "config.local")
        let before = try await repository.status()
        #expect(before.entries.map(\.isUntracked) == (ignored ? [false] : [false, true]))

        let restore = try await repository.restoreVersion(of: "config.local", at: first, message: "Before restoring config.local")
        #expect(repository.read("config.local") == "shared settings\n")
        #expect(try await repository.stashes().first?.message.hasSuffix("Before restoring config.local") == true)

        try await repository.undoRestore(restore)
        #expect(repository.read("config.local") == "my own settings\n")
        #expect(try await repository.status().entries == before.entries)
        #expect(try await repository.stashes().isEmpty)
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
