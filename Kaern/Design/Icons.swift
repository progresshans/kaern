import CoreGraphics

/// The glyphs the canvas boards draw, copied from their SVG markup (WindowBase, TabStates,
/// TabsF, ScreenStatusBar). Each takes the stroke width the board uses at that size.
enum Icons {
    typealias P = SVGIcon.Part

    // MARK: Tabs

    static let close = SVGIcon(10, [.path("M2.5 2.5l5 5M7.5 2.5l-5 5", width: 1.5, cap: .round)])
    /// The drawer's close button (`.xb`).
    static let closeLarge = SVGIcon(12, [.path("M3 3l6 6M9 3l-6 6", width: 1.6, cap: .round)])
    static let plus = SVGIcon(14, [.path("M7 2.5v9M2.5 7h9", width: 1.5, cap: .round)])
    static let arrowLeft = SVGIcon(12, [.path("M7.5 2.5L4 6l3.5 3.5", width: 1.6, cap: .round, join: .round)])
    static let arrowRight = SVGIcon(12, [.path("M4.5 2.5L8 6 4.5 9.5", width: 1.6, cap: .round, join: .round)])
    static let warn = SVGIcon(14, [
        .path("M7 1.8L12.9 12H1.1z", width: 1.2, join: .round, fill: .current),
        .path("M7 5.4v3.2", width: 1.5, cap: .round, stroke: .white),
        .circle(7, 10.3, 0.85, fill: .white),
    ])
    static let error = SVGIcon(14, [
        .circle(7, 7, 6, fill: .current),
        .path("M7 3.8v3.9", width: 1.6, cap: .round, stroke: .white),
        .circle(7, 10.2, 0.9, fill: .white),
    ])
    /// `.fico`: a page with a folded corner (the conflict editor's file).
    static let file = SVGIcon(16, [
        .path("M4 2.5h5.2L12.5 5.8v7.2a.8.8 0 0 1-.8.8H4a.8.8 0 0 1-.8-.8V3.3a.8.8 0 0 1 .8-.8z M9 2.6V6h3.4", width: 1.3, join: .round),
    ])
    static let missingFolder = SVGIcon(16, [
        .path("M2 4.5A1.5 1.5 0 0 1 3.5 3h3l1.5 1.5h4.5A1.5 1.5 0 0 1 14 6v5.5a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.5z", width: 1.4, join: .round),
        .path("M3 14L13.5 2.5", width: 1.4, cap: .round),
    ])

    // MARK: Toolbar

    static let sidebar = SVGIcon(18, [
        .rect(2.5, 3.5, 13, 11, rx: 2.5, width: 1.4),
        .path("M7 3.8v10.4", width: 1.4),
    ])
    static let details = SVGIcon(18, [
        .rect(2.5, 3.5, 13, 11, rx: 2.5, width: 1.4),
        .path("M11 3.8v10.4", width: 1.4),
    ])
    static func branch(_ width: CGFloat) -> SVGIcon {
        SVGIcon(14, [
            .circle(4, 3, 1.6, width: width),
            .circle(4, 11, 1.6, width: width),
            .circle(10, 4.5, 1.6, width: width),
            .path("M4 4.6v4.8M10 6.1c0 2.4-6 1.6-6 3.3", width: width, cap: .round),
        ])
    }
    static let branchToolbar = branch(1.4)
    static let upDown = SVGIcon(width: 10, height: 12, [
        .path("M2.5 4.5L5 2l2.5 2.5M2.5 7.5L5 10l2.5-2.5", width: 1.4, cap: .round, join: .round),
    ])
    static let undo = SVGIcon(16, [.path("M5.5 4L2.5 7l3 3M3 7h6.5a3.5 3.5 0 0 1 0 7H8", width: 1.5, cap: .round, join: .round)])
    static let redo = SVGIcon(16, [.path("M10.5 4l3 3-3 3M13 7H6.5a3.5 3.5 0 0 0 0 7H8", width: 1.5, cap: .round, join: .round)])
    static let fetch = SVGIcon(16, [.path("M13 8a5 5 0 1 1-1.5-3.6M13 2.8v2.8h-2.8", width: 1.5, cap: .round, join: .round)])
    static let pull = SVGIcon(16, [.path("M8 2.5v8M4.6 7.4L8 10.8l3.4-3.4M3.5 13.5h9", width: 1.5, cap: .round, join: .round)])
    static let push = SVGIcon(16, [.path("M8 11V3M4.6 6.1L8 2.7l3.4 3.4M3.5 13.5h9", width: 1.5, cap: .round, join: .round)])
    static let chevronDown = SVGIcon(12, [.path("M3 4.5l3 3 3-3", width: 1.8, cap: .round, join: .round)])
    static let newBranch = SVGIcon(16, [
        .circle(4.5, 3.4, 1.7, width: 1.35),
        .circle(4.5, 12.6, 1.7, width: 1.35),
        .path("M4.5 5.1v5.8M11.5 4v6M8.5 7h6", width: 1.35, cap: .round),
    ])
    static func stash(_ width: CGFloat) -> SVGIcon {
        SVGIcon(16, [.path(
            "M2.5 9.5h3l1 1.6h3l1-1.6h3M2.5 9.5l1.6-5.2a1 1 0 0 1 1-.7h5.8a1 1 0 0 1 1 .7l1.6 5.2v3a1 1 0 0 1-1 1h-11a1 1 0 0 1-1-1z",
            width: width, join: .round
        )])
    }
    static let pop = SVGIcon(16, [.path(
        "M2.5 9.5h3l1 1.6h3l1-1.6h3M2.5 9.5v3a1 1 0 0 0 1 1h9a1 1 0 0 0 1-1v-3M8 7.5V1.8M5.6 4.2L8 1.8l2.4 2.4",
        width: 1.35, cap: .round, join: .round
    )])
    static let review = SVGIcon(16, [
        .rect(2, 2.5, 12, 11, rx: 2, width: 1.4),
        .path("M8 2.8v10.4M4.2 6h2M4.2 9h2M9.8 6h2M9.8 9h2", width: 1.3, cap: .round),
    ])
    static let focus = SVGIcon(16, [
        .path("M2.5 6V3.5a1 1 0 0 1 1-1H6M10 2.5h2.5a1 1 0 0 1 1 1V6M13.5 10v2.5a1 1 0 0 1-1 1H10M6 13.5H3.5a1 1 0 0 1-1-1V10", width: 1.4, cap: .round),
        .circle(8, 8, 1.6, fill: .current),
    ])
    static func search(_ width: CGFloat) -> SVGIcon {
        SVGIcon(14, [
            .circle(6.2, 6.2, 4.2, width: width),
            .path("M9.4 9.4L12.6 12.6", width: width, cap: .round),
        ])
    }

    // MARK: Sidebar

    static let tileLocal = branch(1.6)
    static let tileRemote = SVGIcon(16, [.path("M5 12.5h6.6a2.9 2.9 0 0 0 .3-5.8A4 4 0 0 0 4.3 7.6 2.5 2.5 0 0 0 5 12.5z", width: 1.6, join: .round)])
    static let tileTag = SVGIcon(16, [
        .path("M2.5 3.5v4l6 6 5-5-6-6h-4a1 1 0 0 0-1 1z", width: 1.7, join: .round),
        .circle(5.5, 5.6, 1.1, fill: .current),
    ])
    static let tileStash = stash(1.6)
    /// ScreenMarks' Submodules tile: a box with a box inside.
    static let tileSubmodule = SVGIcon(14, [
        .path("M4 1.8h6a2.2 2.2 0 0 1 2.2 2.2v6a2.2 2.2 0 0 1-2.2 2.2H4A2.2 2.2 0 0 1 1.8 10V4A2.2 2.2 0 0 1 4 1.8z", width: 1.6),
        .filled("M6 5h2a1 1 0 0 1 1 1v2a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z"),
    ])
    static let tileWorktree = SVGIcon(16, [.path(
        "M2.5 4.5a1 1 0 0 1 1-1h3l1.2 1.3h4.8a1 1 0 0 1 1 1V7M2.5 4.5v7a1 1 0 0 0 1 1h3.5M10.5 8.5v5M10.5 10.5c0-1.4 1.4-2 3-2",
        width: 1.5, cap: .round, join: .round
    )])
    static let tilePullRequest = pullRequest(1.6)
    static let rowBranch = branch(1.3)
    static let check = SVGIcon(16, [.path("M3.5 8.4l2.9 2.9 6.1-6.6", width: 2, cap: .round, join: .round)])
    static let folder = SVGIcon(16, [.path("M2.2 5a1 1 0 0 1 1-1h3.1l1.3 1.4h5.2a1 1 0 0 1 1 1V12a1 1 0 0 1-1 1H3.2a1 1 0 0 1-1-1z", width: 1.3, join: .round)])

    // MARK: Pull requests

    /// Two branches with an arrow from one to the other.
    static func pullRequest(_ width: CGFloat) -> SVGIcon {
        SVGIcon(14, [
            .circle(3.5, 3, 1.6, width: width),
            .circle(3.5, 11, 1.6, width: width),
            .circle(10.5, 11, 1.6, width: width),
            .path("M3.5 4.6v4.8M10.5 9.4V5.8a2 2 0 0 0-2-2H6.4M7.9 2.1L6.2 3.8l1.7 1.7", width: width, cap: .round, join: .round),
        ])
    }

    /// Where a pull request stands (its color says the same: `PullRequest.Standing.color`).
    static let prReady = SVGIcon(12, [
        .circle(6, 6, 6, fill: .current),
        .path("M3.5 6.2l1.7 1.7 3.3-3.6", width: 1.5, cap: .round, join: .round, stroke: .white),
    ])
    static let prWaiting = SVGIcon(12, [.circle(6, 6, 4.9, width: 1.6), .circle(6, 6, 2, fill: .current)])
    static let prDraft = SVGIcon(12, [.circle(6, 6, 4.9, width: 1.6)])
    /// Failing in red, closed in gray.
    static let prStopped = SVGIcon(12, [
        .circle(6, 6, 6, fill: .current),
        .path("M4.3 4.3l3.4 3.4M7.7 4.3L4.3 7.7", width: 1.5, cap: .round, stroke: .white),
    ])
    static let prMerged = SVGIcon(12, [
        .circle(6, 6, 6, fill: .current),
        .path("M4.5 3.3v5.4M4.5 5c0 1.7 3 1.3 3 3.2", width: 1.3, cap: .round, stroke: .white),
    ])
    // What happened to a pull request, in its conversation.
    static let eventCommit = SVGIcon(14, [.circle(7, 7, 2.6, width: 1.5), .path("M1 7h3.4M9.6 7H13", width: 1.5, cap: .round)])
    static let eventPush = SVGIcon(14, [.path("M7 10.2V3.4M4.2 6.1L7 3.3l2.8 2.8M3.4 12.2h7.2", width: 1.5, cap: .round, join: .round)])
    static let eventReview = SVGIcon(16, [
        .path("M1.5 8C1.5 8 3.9 3.5 8 3.5C12.1 3.5 14.5 8 14.5 8C14.5 8 12.1 12.5 8 12.5C3.9 12.5 1.5 8 1.5 8z", width: 1.5, join: .round), .circle(8, 8, 2, width: 1.5),
    ])
    static let eventCheck = SVGIcon(14, [.path("M3.4 7.3l2.4 2.4 4.8-5.2", width: 1.8, cap: .round, join: .round)])
    static let eventClose = SVGIcon(14, [.path("M4.4 4.4l5.2 5.2M9.6 4.4l-5.2 5.2", width: 1.7, cap: .round)])
    /// Changes requested: plus and minus.
    static let eventChanges = SVGIcon(14, [.path("M7 2.6v5M4.5 5.1h5M4.5 10.8h5", width: 1.6, cap: .round)])
    static let eventComment = SVGIcon(14, [.path(
        "M3.2 2.8h7.6c.7 0 1.2.5 1.2 1.2v4.5c0 .7-.5 1.2-1.2 1.2H7.3l-2.6 2.1V9.7H3.2c-.7 0-1.2-.5-1.2-1.2V4c0-.7.5-1.2 1.2-1.2z", width: 1.4, join: .round
    )])
    static let eventMerge = SVGIcon(14, [
        .circle(4, 3.2, 1.5, width: 1.4), .circle(4, 10.8, 1.5, width: 1.4), .circle(10.4, 7.4, 1.5, width: 1.4),
        .path("M4 4.7v4.6M4 5c.4 1.6 2.2 2.4 4.9 2.4", width: 1.4, cap: .round),
    ])
    static let eventDot = SVGIcon(14, [.circle(7, 7, 3, fill: .current)])
    /// ⋯ on a comment.
    static let dots = SVGIcon(14, [.circle(3, 7, 1.15, fill: .current), .circle(7, 7, 1.15, fill: .current), .circle(11, 7, 1.15, fill: .current)])
    /// A comment on a whole file.
    static let comment = SVGIcon(14, [.path(
        "M3.2 2.8h7.6A1.2 1.2 0 0 1 12 4v4.5a1.2 1.2 0 0 1-1.2 1.2H7.3l-2.6 2.1V9.7H3.2A1.2 1.2 0 0 1 2 8.5V4a1.2 1.2 0 0 1 1.2-1.2z", width: 1.4, join: .round
    )])
    static let eventEdit = SVGIcon(14, [.path("M3 11l.6-2.6 5.6-5.6a1.1 1.1 0 0 1 1.6 0l.4.4a1.1 1.1 0 0 1 0 1.6L5.6 10.4z", width: 1.4, join: .round)])
    /// A conversation on a line that isn't resolved (a file's row).
    static let bubble = SVGIcon(14, [.filled(
        "M3 2.3h8A1.6 1.6 0 0 1 12.6 3.9v4.6A1.6 1.6 0 0 1 11 10.1H7.4l-2.9 2.3v-2.3H3A1.6 1.6 0 0 1 1.4 8.5V3.9A1.6 1.6 0 0 1 3 2.3z"
    )])
    /// Nothing comes from the server: no network, or no answer.
    static func cloudOff(_ width: CGFloat) -> SVGIcon {
        SVGIcon(16, [.path(
            "M5 12.5h6.4M13.6 11.4a2.9 2.9 0 0 0-1.7-4.7A4 4 0 0 0 6.6 4.1M4.6 6.6a4 4 0 0 0-.3 1A2.5 2.5 0 0 0 5 12.5M2.8 2.8l10.4 10.4",
            width: width, cap: .round, join: .round
        )])
    }
    static func clock(_ width: CGFloat) -> SVGIcon {
        SVGIcon(16, [.circle(8, 8, 5.6, width: width), .path("M8 4.9V8l2.1 1.4", width: width, cap: .round, join: .round)])
    }
    static func key(_ width: CGFloat) -> SVGIcon {
        SVGIcon(16, [.circle(5.4, 10.6, 2.9, width: width), .path("M7.5 8.5l5.4-5.4M10.7 5.3l1.8 1.8", width: width, cap: .round, join: .round)])
    }

    // MARK: Signatures and worktrees (ScreenMarks)

    private static let shield = "M8 1.6l5.2 2.1v3.9c0 3.3-2.2 5.6-5.2 6.9-3-1.3-5.2-3.6-5.2-6.9V3.7z"
    /// The Commit column header's legend button.
    static let shieldOutline = SVGIcon(16, [.path(shield, width: 1.5)])
    static let shieldVerified = SVGIcon(16, [
        .filled(shield),
        .path("M5.5 8.1l1.8 1.8 3.2-3.6", width: 1.7, cap: .round, join: .round, stroke: .white),
    ])
    static let shieldUnknown = SVGIcon(16, [
        .filled(shield),
        .path("M6.5 6.5a1.6 1.6 0 1 1 2.3 1.4c-.5.3-.8.6-.8 1.1", width: 1.5, cap: .round, stroke: .white),
        .circle(8, 10.9, 0.9, fill: .white),
    ])
    static let shieldBad = SVGIcon(16, [
        .filled(shield),
        .path("M6.3 6.3l3.4 3.4M9.7 6.3l-3.4 3.4", width: 1.6, cap: .round, stroke: .white),
    ])
    /// A branch checked out in another worktree (`.wtb`, `.wtin`): a folder with a plus.
    static let worktreeMark = SVGIcon(16, [
        .path("M1.8 4.6a1 1 0 0 1 1-1h3l1.2 1.3h6.2a1 1 0 0 1 1 1V12a1 1 0 0 1-1 1H2.8a1 1 0 0 1-1-1z", width: 1.4, join: .round),
        .path("M6 10.6h4M8 8.6v4", width: 1.4, cap: .round),
    ])

    // MARK: History labels

    static let labelHead = SVGIcon(10, [.path("M2 5.3l2 2 4-4.6", width: 1.7, cap: .round, join: .round)])
    static let labelLocal = SVGIcon(16, [
        .rect(3, 3.5, 10, 7, rx: 1.2, width: 1.4),
        .path("M1.8 12.5h12.4", width: 1.4, cap: .round),
    ])
    static let labelRemote = SVGIcon(16, [.path("M5 12.5h6.6a2.9 2.9 0 0 0 .3-5.8A4 4 0 0 0 4.3 7.6 2.5 2.5 0 0 0 5 12.5z", width: 1.5, join: .round)])
    static let labelTag = SVGIcon(16, [.path("M2.5 3.5v4l6 6 5-5-6-6h-4a1 1 0 0 0-1 1z", width: 1.6, join: .round)])
    static let copy = SVGIcon(14, [
        .rect(4.6, 4.6, 7.4, 7.4, rx: 1.6, width: 1.3),
        .path("M2.6 9.2V3.4a.8.8 0 0 1 .8-.8h5.8", width: 1.3, cap: .round),
    ])

    // MARK: Status bar

    static let rebase = SVGIcon(14, [
        .circle(4, 3, 1.6, width: 1.5),
        .circle(4, 11, 1.6, width: 1.5),
        .circle(10.5, 7, 1.6, width: 1.5),
        .path("M4 4.6v4.8M8.9 7H6.5a2.5 2.5 0 0 0-2.5 2.5", width: 1.5, cap: .round),
    ])
    static let conflict = SVGIcon(14, [
        .circle(7, 7, 6, fill: .current),
        .path("M4.8 4.8l4.4 4.4M9.2 4.8L4.8 9.2", width: 1.6, cap: .round, stroke: .white),
    ])
    static let detached = SVGIcon(14, [
        .path("M7 1.6L12.4 7 7 12.4 1.6 7z", width: 1.6, join: .round),
        .circle(7, 7, 1.6, fill: .current),
    ])
    static let info = SVGIcon(14, [
        .circle(7, 7, 6, fill: .current),
        .path("M7 6.2v4", width: 1.6, cap: .round, stroke: .white),
        .circle(7, 4.1, 0.9, fill: .white),
    ])
    /// WindowRepoSidebar's missing folder: a folder with a question mark.
    static let folderQuestion = SVGIcon(16, [
        .path("M2 4.5A1.5 1.5 0 0 1 3.5 3h3l1.5 1.5h4.5A1.5 1.5 0 0 1 14 6v5.5a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.5z", width: 1.3, join: .round),
        .path("M6.9 7.4a1.2 1.2 0 1 1 1.6 1.1c-.4.2-.5.4-.5.8", width: 1.2, cap: .round),
        .circle(8, 11, 0.6, fill: .current),
    ])
    /// ScreenRepos: a filled folder (the repository column).
    static let folderFilled = SVGIcon(16, [.filled("M2.2 5a1 1 0 0 1 1-1h3.1l1.3 1.4h5.2a1 1 0 0 1 1 1V12a1 1 0 0 1-1 1H3.2a1 1 0 0 1-1-1z")])
    /// ScreenInit's banner: a cloud (the repository is only on this Mac).
    static let cloud = SVGIcon(16, [.path("M5 12.5h6.6a2.9 2.9 0 0 0 .3-5.8A4 4 0 0 0 4.3 7.6 2.5 2.5 0 0 0 5 12.5z", width: 1.4, join: .round)])

    // MARK: Compare

    static let arrowRightLong = SVGIcon(14, [.path("M2.5 7h9M8.5 4l3 3-3 3", width: 1.5, cap: .round, join: .round)])
    static let checkSmall = SVGIcon(12, [.path("M2.6 6.3l2.2 2.2 4.6-5", width: 1.8, cap: .round, join: .round)])
    static let swap = SVGIcon(14, [.path("M3 5h8.5M9 2.5L11.5 5 9 7.5M11 9H2.5M5 6.5L2.5 9 5 11.5", width: 1.4, cap: .round, join: .round)])
}
