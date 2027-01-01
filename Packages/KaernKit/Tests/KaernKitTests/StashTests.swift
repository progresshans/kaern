import Foundation
import Testing
@testable import KaernKit

@Suite("Stashes (integration)", .hangGuard)
struct StashTests {
    @Test func branchNameFromTheMessage() {
        #expect(StashDetails.branch(fromMessage: "On develop: release notes draft") == "develop")
        #expect(StashDetails.branch(fromMessage: "WIP on feature/x: 1d77f5b chore: bump") == "feature/x")
        #expect(StashDetails.branch(fromMessage: "Before reset to c92aa17") == nil)
    }

    @Test func detailsListTrackedAndUntrackedChanges() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("# Changelog\n\n## 1.0\n", to: "docs/CHANGELOG.md")
        let base = try await repository.commitAll("add changelog")
        try repository.write("# Changelog\n\n## Unreleased\n- Fixed\n\n## 1.0\n", to: "docs/CHANGELOG.md")
        try repository.write("notes\n", to: "docs/release-notes/0.9.4.md")
        try await repository.stash(message: "release notes draft", includeUntracked: true)
        let stash = try #require(try await repository.stashes().first)

        let details = try await repository.stashDetails(stash)
        #expect(details.baseID == base)
        #expect(details.branch == "main")
        #expect(details.includesUntracked)
        #expect(details.files.map(\.path) == ["docs/CHANGELOG.md", "docs/release-notes/0.9.4.md"])
        #expect(details.files[0].lineStat == LineStat(additions: 3, deletions: 0))
        #expect(details.files[1].isNewFile)
        #expect(details.untrackedPaths == ["docs/release-notes/0.9.4.md"])
    }

    @Test func undoingAnApplyPutsTheWorkingTreeBack() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a\n", to: "a.txt")
        try repository.write("b\n", to: "b.txt")
        try await repository.commitAll("first")
        try repository.write("a stashed\n", to: "a.txt")
        try await repository.stash(message: "stashed", includeUntracked: false)
        // Something else was going on in the working tree before applying.
        try repository.write("b edited\n", to: "b.txt")
        try await repository.stage(["b.txt"])
        let before = await repository.stashCreate()
        #expect(before != nil)
        let stash = try #require(try await repository.stashes().first)
        try await repository.applyStash(stash, pop: false)
        #expect(repository.read("a.txt") == "a stashed\n")

        // What ⌘Z does: back to HEAD, then the state from before the apply.
        try await repository.reset(to: "HEAD", mode: .hard)
        try await repository.applyStash(object: try #require(before))
        #expect(repository.read("a.txt") == "a\n")
        #expect(repository.read("b.txt") == "b edited\n")
        let status = try await repository.status()
        #expect(status.entries.first { $0.path == "b.txt" }?.hasStagedChanges == true)
    }

    @Test func branchFromStash() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a\n", to: "a.txt")
        try await repository.commitAll("first")
        try repository.write("a changed\n", to: "a.txt")
        try await repository.stash(message: "idea", includeUntracked: false)
        let stash = try #require(try await repository.stashes().first)
        try await repository.createBranch("idea", from: stash)
        #expect(try await repository.status().branch == "idea")
        #expect(repository.read("a.txt") == "a changed\n")
        #expect(try await repository.stashes().isEmpty)
    }

    /// What's in the way when a stash is to come out again: its files that have changes, or that are there as new ones.
    @Test func knowsWhatIsInTheWayOfAStash() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        for name in ["a.txt", "b.txt", "c d.txt"] { try repository.write("one\n", to: name) }
        try await repository.commitAll("first")
        try repository.write("two\n", to: "a.txt")
        try repository.write("two\n", to: "c d.txt")
        try repository.write("new\n", to: "new.txt")
        let stash = try #require(try await repository.stashAll(message: "Before", includeUntracked: true))
        #expect(try await repository.changedFiles(ofStash: stash).isEmpty)
        // (Another file's changes aren't in its way.)
        try repository.write("two\n", to: "b.txt")
        #expect(try await repository.changedFiles(ofStash: stash).isEmpty)
        try repository.write("three\n", to: "c d.txt")
        try repository.write("mine\n", to: "new.txt")
        #expect(try await repository.changedFiles(ofStash: stash) == ["c d.txt", "new.txt"])
        // One whose change was only staged, and the old name of one that got another.
        try await repository.git(["reset", "-q", "--hard"])
        try repository.write("staged\n", to: "a.txt")
        try await repository.git(["add", "a.txt"])
        try repository.write("one\n", to: "a.txt")
        try await repository.git(["mv", "b.txt", "z.txt"])
        let staged = try #require(try await repository.stashAll(message: "Staged", includeUntracked: true))
        #expect(try await repository.changedFiles(ofStash: staged).isEmpty)
        try repository.write("three\n", to: "a.txt")
        try repository.write("three\n", to: "b.txt")
        #expect(try await repository.changedFiles(ofStash: staged) == ["a.txt", "b.txt"])
        // One that a commit has by now goes away with that commit.
        try await repository.git(["reset", "-q", "--hard"])
        try repository.write("three\n", to: "c d.txt")
        try repository.write("mine\n", to: "new.txt")
        try await repository.git(["add", "new.txt"])
        try await repository.git(["commit", "-q", "-m", "second", "--", "new.txt", "c d.txt"])
        #expect(try await repository.changedFiles(ofStash: stash).isEmpty)
    }

    /// Before git takes out a stash that had something staged it unstages what's staged now, and that's lost when it can't go on.
    /// With something staged it never can, whatever file that is, so it isn't begun.
    @Test func aStagedOnlyCollisionNeverRestoresHalfTheStash() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        for name in ["a", "b"] { try repository.write("before\n", to: name) }
        try await repository.commitAll("first")
        for name in ["a", "b"] { try repository.write("staged\n", to: name) }
        try await repository.git(["add", "a", "b"])
        try repository.write("before\n", to: "a")
        let object = try #require(try await repository.stashAll(message: "Before checkout", includeUntracked: true))
        try repository.write("after checkout\n", to: "a")
        let index = try await repository.git(["write-tree"]).text
        await #expect(throws: GitError.self) { try await repository.popStash(object: object) }
        #expect(try await repository.git(["write-tree"]).text == index)
        #expect(try await repository.git(["diff", "--name-only", "HEAD"]).text == "a\n")
        #expect(await repository.stash(withObject: object) != nil)
        try repository.write("before\n", to: "a")
        try await repository.popStash(object: object)
        #expect(try await repository.indexDifferences(from: "HEAD") == ["a", "b"])
        #expect(try await repository.git(["diff", "--name-only"]).text == "a\n")
    }

    @Test func preparedRestoreRechecksItsDestinationAndEntry() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("start\n", to: "base")
        try await repository.commitAll("first")
        let path = "new [file].txt"
        try repository.write("saved\n", to: path)
        let object = try #require(try await repository.stashAll(message: "first", includeUntracked: true))
        let plan = try await repository.prepareStashRestoration(object)
        #expect(plan.base == (await repository.resolve("HEAD")))
        // A checkout hook put an untracked file here after preflight.
        try repository.write("later\n", to: path)
        await #expect(throws: GitError.self) { try await repository.popStash(plan) }
        #expect(try String(contentsOf: repository.root.appending(path: path), encoding: .utf8) == "later\n")
        // The saved entry now has another number. Pop only the original.
        let later = try #require(try await repository.stashAll(message: "second", includeUntracked: true))
        try await repository.popStash(plan)
        #expect(try String(contentsOf: repository.root.appending(path: path), encoding: .utf8) == "saved\n")
        #expect(try await repository.stashes().map(\.id) == [later])
        await #expect(throws: GitError.self) { try await repository.prepareStashRestoration(object) }
    }

    @Test func anUnreadableIndexIsNotACleanIndex() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("before\n", to: "a")
        try await repository.commitAll("first")
        try repository.write("after\n", to: "a")
        let object = try #require(try await repository.stashAll(message: "saved", includeUntracked: true))
        let runner = GitRunner(extraEnvironment: [
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_INDEX_FILE": repository.root.appending(path: "a").path(percentEncoded: false),
        ])
        let unreadable = GitRepository(root: repository.root, gitDirectory: repository.gitDirectory, runner: runner)
        await #expect(throws: GitError.self) { try await unreadable.prepareStashRestoration(object) }
        #expect(try await repository.stashes().map(\.id) == [object])
        #expect(try await repository.git(["status", "--porcelain"]).text.isEmpty)
    }

    @Test func whatIsStagedStaysWhenAStashCantComeOut() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        for name in ["a.txt", "b.txt", "other.txt"] { try repository.write("one\n", to: name) }
        try await repository.commitAll("first")
        func staged(_ name: String) async throws -> String { try await repository.git(["show", ":" + name]).text }
        /// Staged, with the folder as it was committed: only the index has it.
        func stage(_ name: String) async throws {
            try repository.write("mine\n", to: name)
            try await repository.git(["add", name])
            try repository.write("one\n", to: name)
        }
        try repository.write("two\n", to: "a.txt")
        try repository.write("two\n", to: "b.txt")
        try await repository.git(["add", "b.txt"])
        let stash = try #require(try await repository.stashAll(message: "With b staged", includeUntracked: true))
        for name in ["other.txt", "a.txt", "b.txt"] {
            try await stage(name)
            #expect(try await repository.changedFiles(ofStash: stash) == [name])
            await #expect(throws: GitError.self) { try await repository.popStash(object: stash) }
            #expect(try await staged(name) == "mine\n", "\(name) is still staged")
            #expect(await repository.stash(withObject: stash) != nil)
            try await repository.git(["reset", "-q", "--hard"])
        }
        try await repository.popStash(object: stash)
        #expect(try await staged("b.txt") == "two\n")
        #expect(try await staged("a.txt") == "one\n")

        // A stash with nothing staged comes out beside another file's, and not over its own.
        try await repository.git(["reset", "-q", "--hard"])
        try repository.write("two\n", to: "a.txt")
        let plain = try #require(try await repository.stashAll(message: "Nothing staged", includeUntracked: true))
        try await stage("a.txt")
        #expect(try await repository.changedFiles(ofStash: plain) == ["a.txt"])
        try await repository.git(["reset", "-q", "--hard"])
        try await stage("other.txt")
        #expect(try await repository.changedFiles(ofStash: plain).isEmpty)
        try await repository.popStash(object: plain)
        #expect(try await staged("other.txt") == "mine\n")
    }
}
