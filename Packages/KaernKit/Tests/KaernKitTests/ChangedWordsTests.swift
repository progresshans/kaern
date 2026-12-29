import Foundation
import Testing
@testable import KaernKit

@Suite("Changed words, a line at a time", .hangGuard) struct ChangedWordsTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Whatever the order the rows are drawn in, a line has the marks it has when the whole hunk is compared.
    @Test func saysWhatComparingTheWholeHunkSays() {
        var dice = Dice(state: 7)
        let words = ["guard", "sample", "watts", "let", "return", "markers", "count", "0", "=", "{", "}"]
        func text() -> String { (0 ..< Int.random(in: 1 ... 6, using: &dice)).map { _ in words.randomElement(using: &dice)! }.joined(separator: " ") }
        var marked = 0
        for hunk in 0 ..< 400 {
            var lines: [DiffLine] = []
            func add(_ kind: DiffLine.Kind, _ text: String) { lines.append(DiffLine(id: lines.count, kind: kind, text: text, oldNumber: nil, newNumber: nil)) }
            for _ in 0 ..< Int.random(in: 1 ... 5, using: &dice) {
                for _ in 0 ..< Int.random(in: 0 ... 2, using: &dice) { add(.context, text()) }
                // Some runs are longer than the 64 pairs that are all tried.
                let most = hunk % 5 == 0 ? 12 : 4
                let old = (0 ..< Int.random(in: 0 ... most, using: &dice)).map { _ in text() }
                for line in old { add(.deletion, line) }
                if Int.random(in: 0 ..< 6, using: &dice) == 0 { add(.noNewline, "\\ No newline at end of file") }
                for row in 0 ..< Int.random(in: 0 ... most, using: &dice) {
                    // An edit of the line across from it, or another line.
                    add(.addition, row < old.count && Bool.random(using: &dice) ? old[row] + " " + words.randomElement(using: &dice)! : text())
                }
                if Int.random(in: 0 ..< 6, using: &dice) == 0 { add(.noNewline, "\\ No newline at end of file") }
            }
            let whole = InlineDiff.highlights(for: lines.map { ($0.id, $0.kind, $0.text) })
            let changed = ChangedWords(lines)
            for line in lines.shuffled(using: &dice) {
                #expect(changed.ranges(of: line) == whole[line.id], "line \(line.id) of \(lines.map { "\($0.kind) \($0.text)" })")
            }
            marked += whole.count
        }
        #expect(marked > 500)
    }

    @Test func leavesTheRestOfABigHunkAlone() {
        // 20,000 lines rewritten: the one that's drawn is compared, in no time.
        var lines = (0 ..< 20_000).map { DiffLine(id: $0, kind: .deletion, text: "let value\($0) = old", oldNumber: nil, newNumber: nil) }
        lines += (0 ..< 20_000).map { DiffLine(id: 20_000 + $0, kind: .addition, text: "let value\($0) = new", oldNumber: nil, newNumber: nil) }
        let changed = ChangedWords(lines)
        let text = Array("let value19999 = new")
        #expect(changed.ranges(of: lines[39_999])?.map { String(text[$0]) } == ["new"])
        #expect(changed.ranges(of: lines[19_999])?.count == 1)
        #expect(changed.ranges(of: DiffLine(id: 5, kind: .context, text: "", oldNumber: nil, newNumber: nil)) == nil)
    }
}
