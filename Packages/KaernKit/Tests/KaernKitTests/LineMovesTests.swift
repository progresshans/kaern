import Foundation
import Testing
@testable import KaernKit

@Suite("Lines that move along", .hangGuard)
struct LineMovesTests {
    private static func text(_ lines: some Sequence<String>) -> String { lines.map { $0 + "\n" }.joined() }

    @Test func followsLinesFromCommitToCommit() async throws {
        let repository = try await TestRepositories.make()
        defer { TestRepositories.remove(repository) }
        let before = (1 ... 20).map { "line \($0)" }
        try repository.write(Self.text(before), to: "docs/a.md")
        try repository.write(Self.text(before), to: "same.md")
        try repository.write(Self.text(before), to: "[x].md")
        let old = try await repository.commitAll("one")
        // Two new ones at the top, the 5th changed, the 10th gone, one after the 15th.
        var after = before
        after.insert("after 15", at: 15)
        after.remove(at: 9)
        after[4] = "line 5, changed"
        after.insert(contentsOf: ["top 1", "top 2"], at: 0)
        try repository.write(Self.text(after), to: "docs/a.md")
        try FileManager.default.removeItem(at: repository.root.appending(path: "[x].md"))
        let new = try await repository.commitAll("two")

        let moves = try await repository.lineMoves(in: ["docs/a.md", "same.md", "[x].md"], from: old, to: new)
        #expect(Set(moves.keys) == ["docs/a.md", "[x].md"], "one that's the same isn't in the answer")
        let a = try #require(moves["docs/a.md"])
        #expect([1, 4, 5, 6, 9, 10, 11, 15, 16, 20].map(a.line) == [3, 6, nil, 8, 11, nil, 12, 16, 18, 22])
        for (at, line) in before.enumerated() { if let now = a.line(at + 1) { #expect(after[now - 1] == line) } }
        // Several in a row stay together, or they aren't the same lines anymore.
        #expect(a.lines(6 ... 9) == 8 ... 11)
        #expect(a.lines(4 ... 6) == nil)
        #expect(a.lines(9 ... 11) == nil)
        #expect(a.lines(15 ... 16) == nil)
        #expect(moves["[x].md"]?.line(1) == nil)
        #expect(LineMoves().lines(3 ... 7) == 3 ... 7)
        #expect(try await repository.lineMoves(in: ["docs/a.md"], from: old, to: old).isEmpty)
        await #expect(throws: (any Error).self) { try await repository.lineMoves(in: ["docs/a.md"], from: String(repeating: "0", count: 40), to: new) }
    }
}
