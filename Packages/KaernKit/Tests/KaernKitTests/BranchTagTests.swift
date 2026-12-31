import Foundation
import Testing
@testable import KaernKit

@Suite("Branches and tags (integration)", .hangGuard)
struct BranchTagTests {
    @Test func renamesBranchesAndRemembersRecentOnes() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a\n", to: "a.txt")
        try await repository.commitAll("base")
        try await repository.createBranch("topic", startPoint: nil, checkout: true)
        try await repository.switchBranch("main")
        try await repository.createBranch("other", startPoint: nil, checkout: true)

        let recent = await repository.recentlyCheckedOut()
        #expect(Array(recent.prefix(3)) == ["other", "main", "topic"])

        try await repository.renameBranch("topic", to: "feature/topic")
        let refs = try await repository.refs()
        #expect(refs.localBranches.map(\.name).sorted() == ["feature/topic", "main", "other"])
    }

    @Test func createsLightweightAndAnnotatedTags() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a\n", to: "a.txt")
        let head = try await repository.commitAll("base")

        #expect(await repository.isValidTagName("v1.0.0"))
        #expect(!(await repository.isValidTagName("bad name")))
        try await repository.createTag("v1.0.0", at: head, message: nil)
        try await repository.createTag("v1.0.1", at: head, message: "First patch")
        let type = try await repository.git(["cat-file", "-t", "v1.0.1"]).text
        #expect(type.trimmingCharacters(in: .whitespacesAndNewlines) == "tag")
        let refs = try await repository.refs()
        #expect(Set(refs.tags.map(\.name)) == ["v1.0.0", "v1.0.1"])
        // Annotated tags are peeled to the commit.
        #expect(refs.tags.allSatisfy { $0.target == head })

        try await repository.deleteTag("v1.0.0")
        let after = try await repository.refs()
        #expect(after.tags.map(\.name) == ["v1.0.1"])
    }

    @Test func deletesATagHereAndOnTheRemoteAndBringsItBack() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a\n", to: "a.txt")
        let head = try await repository.commitAll("base")
        let remote = FileManager.default.temporaryDirectory.appending(path: "kaern-remote-\(UUID().uuidString).git")
        defer { try? FileManager.default.removeItem(at: remote) }
        try await RepositoryTests.runner.run(["init", "-q", "--bare", "-b", "main", remote.path(percentEncoded: false)], in: nil)
        try await repository.addRemote("origin", url: remote.path(percentEncoded: false))
        try await repository.createTag("v1.0", at: head, message: "One")
        try await repository.pushTag("v1.0", to: "origin")
        // A branch with the tag's name on the remote: deleting the tag leaves it.
        try await repository.git(["push", "-q", "origin", "\(head):refs/heads/v1.0"])

        // Here: deleted, then made again from its object, still annotated (what ⌘Z does).
        let object = try #require(await repository.resolve("refs/tags/v1.0"))
        try await repository.deleteTag("v1.0")
        #expect(await repository.resolve("refs/tags/v1.0") == nil)
        try await repository.restoreTag("v1.0", object: object)
        #expect(await repository.resolve("refs/tags/v1.0") == object)
        #expect(try await repository.git(["cat-file", "-t", "v1.0"]).text.trimmingCharacters(in: .whitespacesAndNewlines) == "tag")

        // On the remote.
        #expect(try await repository.deleteRemoteTag("v1.0", on: "origin"))
        let left = try await repository.git(["ls-remote", "origin"]).text
        #expect(!left.contains("refs/tags/v1.0"))
        #expect(left.contains("refs/heads/v1.0"))
        // Not there any more: nothing to delete, not a failure.
        #expect(try await repository.deleteRemoteTag("v1.0", on: "origin") == false)
    }

    @Test func listsTagsNewestFirstWithDates() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a\n", to: "a.txt")
        let first = try await repository.commitAll("first")
        try await repository.git(["tag", "v1.0"], input: nil)
        try repository.write("b\n", to: "a.txt")
        let second = try await repository.commitAll("second")
        // An annotated tag made "later" than the lightweight one, on the newer commit.
        try await repository.git(["-c", "user.name=T", "-c", "user.email=t@kaern.invalid", "tag", "-a", "v2.0", "-m", "Two"])
        try await repository.git(["update-ref", "refs/tags/v0.9", first])

        let tags = try await repository.tags()
        #expect(Set(tags.map(\.name)) == ["v0.9", "v1.0", "v2.0"])
        #expect(tags.first { $0.name == "v2.0" }?.target == second)
        #expect(tags.first { $0.name == "v1.0" }?.target == first)
        #expect(tags.allSatisfy { $0.date != nil })
        // Sorted by date, newest first.
        let dates = tags.compactMap(\.date)
        #expect(dates == dates.sorted(by: >))
    }

    @Test func lightStatusFoldsUntrackedFolders() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        try repository.write("a\n", to: "a.txt")
        try await repository.commitAll("base")
        try repository.write("x\n", to: "new/one.txt")
        try repository.write("y\n", to: "new/two.txt")

        let full = try await repository.status()
        let light = try await repository.status(untrackedFiles: .normal)
        #expect(full.entries.map(\.path).sorted() == ["new/one.txt", "new/two.txt"])
        #expect(light.entries.map(\.path) == ["new/"])
        #expect(!light.isClean)
    }

    @Test func suggestsTheNextVersionTag() {
        #expect(TagNaming.suggestion(after: []) == nil)
        #expect(TagNaming.suggestion(after: ["nightly", "latest"]) == nil)
        #expect(TagNaming.suggestion(after: ["v0.9.2", "v0.9.3-alpha.6", "v0.9.3-alpha.7"]) == "v0.9.3-alpha.8")
        #expect(TagNaming.suggestion(after: ["v0.9.3-alpha.7", "v0.9.3"]) == "v0.9.4-alpha.1")
        #expect(TagNaming.suggestion(after: ["1.2.3", "1.10.0"]) == "1.10.1")
        #expect(TagNaming.suggestion(after: ["v2.0.0-rc.1", "v2.0.0-beta.3"]) == "v2.0.0-rc.2")
        // Tags with nothing after the prefix used to end the app.
        #expect(TagNaming.suggestion(after: ["v", "V", "-", "v-", "v-beta"]) == nil)
        #expect(TagNaming.suggestion(after: ["v", "v1.0.0", "v-"]) == "v1.0.1")
    }

    /// git forgets what its configuration has about a branch when that's deleted. Undo writes it down again.
    @Test func aBranchComesBackWithItsSettings() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        #expect(await repository.settings(ofBranch: "main").isEmpty)
        try repository.write("a\n", to: "a.txt")
        let tip = try await repository.commitAll("first")
        try await repository.git(["branch", "fix"])
        try await repository.git(["branch", "fix.y"])
        for (key, value) in [("fix.remote", "origin"), ("fix.merge", "refs/pull/15/head"), ("fix.merge", "refs/heads/more"), ("fix.pushRemote", "mine"),
                             ("fix.description", "Two\nlines = one text"), ("fix.y.remote", "elsewhere")] {
            try await repository.git(["config", "--add", "branch.\(key)", value])
        }
        let settings = await repository.settings(ofBranch: "fix")
        #expect(settings.map { "\($0.key)=\($0.value)" } == ["remote=origin", "merge=refs/pull/15/head", "merge=refs/heads/more", "pushremote=mine",
                                                             "description=Two\nlines = one text"])
        try await repository.deleteBranch("fix", force: true)
        #expect(await repository.settings(ofBranch: "fix").isEmpty)
        try await repository.createBranch("fix", startPoint: tip, checkout: false)
        try await repository.restore(settings, ofBranch: "fix")
        #expect(await repository.settings(ofBranch: "fix") == settings)
        #expect(await repository.settings(ofBranch: "fix.y") == [BranchSetting(key: "remote", value: "elsewhere")])
    }
}
