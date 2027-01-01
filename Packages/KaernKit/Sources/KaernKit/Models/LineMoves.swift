/// Where the lines of a file are in a later version of it.
public struct LineMoves: Sendable, Hashable {
    /// What changed in between, without lines around it.
    private var hunks: [DiffHunk] = []
    private var isGone = false

    /// The file is the same in both.
    public init() {}

    /// `diff` has no lines around the changes (`contextLines: 0`).
    public init(_ diff: FileDiff) {
        hunks = diff.hunks
        // (What isn't text has no lines to follow.)
        isGone = diff.isDeletedFile || diff.isBinary
    }

    /// Where a line is now. `nil`: it changed, or it's gone.
    public func line(_ number: Int) -> Int? {
        guard !isGone else { return nil }
        var moved = number
        for hunk in hunks {
            // One that only adds lines names the line they come after.
            guard number >= hunk.oldStart + (hunk.oldCount == 0 ? 1 : 0) else { break }
            guard number >= hunk.oldStart + hunk.oldCount else { return nil }
            moved += hunk.newCount - hunk.oldCount
        }
        return moved
    }

    /// Where lines in a row are now. `nil`: one of them changed, or something came in between.
    public func lines(_ numbers: ClosedRange<Int>) -> ClosedRange<Int>? {
        guard let first = line(numbers.lowerBound), let last = line(numbers.upperBound), last - first == numbers.count - 1,
              numbers.allSatisfy({ line($0) != nil }) else { return nil }
        return first ... last
    }
}
