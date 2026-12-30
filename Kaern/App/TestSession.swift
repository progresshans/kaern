#if DEBUG
import AppKit
import ObjectiveC

/// An instance on a test session: a Debug build launched with `-KaernSessionFile <path>`.
/// Each session has its own settings, git config and credentials:
/// - `<session>.settings.plist`: settings used directly by a manual session, or archived
///   from the flow launcher's private macOS preferences domain (`UserDefaults.kaern`)
/// - `<session>.gitconfig`: git's global config, unless the launcher passes `GIT_CONFIG_GLOBAL`
/// - `<session>.credentials`: what a sign-in hands to git's credential helper
enum TestSession {
    /// The session file without its extension: `/tmp/run/session-test` for `session-test.json`.
    static var stem: String? {
        SessionStore.testSessionPath.map { (($0 as NSString).expandingTildeInPath as NSString).deletingPathExtension }
    }

    /// The ID of the build the flow checks start (`checks/build.sh`). macOS keeps what you allow an app by its ID, and by
    /// who signed it: under Kaern's own ID that build passes for the Kaern you use, and each takes the other's permissions away.
    static let checksBuildID = "com.progresshans.kaern.checks"

    /// The checks' build ends here when nobody gave it a test session. It stays among the Dock's recent apps after a check,
    /// and a click there would open it on your own repositories, settings and sign-ins.
    static func endUnlessTesting() {
        guard Bundle.main.bundleIdentifier == checksBuildID, stem == nil else { return }
        let note = "This Kaern is the flow checks' own: checks/launch.sh starts it on a test session.\n"
        FileHandle.standardError.write(Data(note.utf8))
        exit(0)
    }

    /// `-KaernDebugWindowsAside <points>`: how far to the right of where they'd be this instance's windows are put,
    /// far enough to be beside every screen (`AppWindow`). `nil`: they stay where they are put.
    static var windowsAside: CGFloat? {
        let points = UserDefaults.standard.double(forKey: "KaernDebugWindowsAside")
        return stem != nil && points > 0 ? points : nil
    }

    /// Environment for every git command a test instance runs.
    static func gitEnvironment() -> [String: String] {
        guard let stem else { return [:] }
        let inherited = ProcessInfo.processInfo.environment
        var environment: [String: String] = [:]
        if inherited["GIT_CONFIG_GLOBAL"] == nil {
            let config = stem + ".gitconfig"
            if !FileManager.default.fileExists(atPath: config) {
                // An identity of its own, so commits in sample repositories work.
                try? "[user]\n\tname = Kaern Test\n\temail = test@kaern.invalid\n"
                    .write(toFile: config, atomically: true, encoding: .utf8)
            }
            environment["GIT_CONFIG_GLOBAL"] = config
        }
        // Credentials go to a file, never the Keychain: an empty credential.helper clears the
        // helpers git's other config lists (osxkeychain) before the file-based one.
        let count = Int(inherited["GIT_CONFIG_COUNT"] ?? "") ?? 0
        environment["GIT_CONFIG_KEY_\(count)"] = "credential.helper"
        environment["GIT_CONFIG_VALUE_\(count)"] = ""
        environment["GIT_CONFIG_KEY_\(count + 1)"] = "credential.helper"
        environment["GIT_CONFIG_VALUE_\(count + 1)"] = "store --file=" + shellQuoted(stem + ".credentials")
        environment["GIT_CONFIG_COUNT"] = String(count + 2)
        return environment
    }

    /// This instance's launch arguments, to start it again on the same test session.
    static var launchArguments: [String] { Array(ProcessInfo.processInfo.arguments.dropFirst()) }

    private static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// With its windows aside, this instance's screens answer as if they stood that far to the right as well, where
    /// its windows are. What AppKit places by the screen then opens by its window, beside every screen, instead of
    /// at the edge of yours, and the composite pictures (`DebugDriver.compositeRep`) have it where it belongs:
    /// - Popovers (and windows centered on the screen) go by the screen's `visibleFrame`: always moved.
    /// - Menus go by its `frame`: moved while a menu tracks. Moved for a popover too, it would put the popover that
    ///   distance further still.
    /// - A popover that opens below its place goes to the left edge of that all the same, in a window that is on no screen
    ///   (macOS 27): it's put where it belongs after (`ScreensAside.place`).
    /// Call once, before the first window.
    static func moveScreensAside() {
        guard let aside = windowsAside else { return }
        ScreensAside.noteAnchors()
        ScreensAside.shift(#selector(getter: NSScreen.visibleFrame)) { aside }
        ScreensAside.shift(#selector(getter: NSScreen.frame)) { ScreensAside.menus > 0 ? aside : 0 }
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in ScreensAside.menus += 1 }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { _ in
            ScreensAside.menus = max(ScreensAside.menus - 1, 0)
        }
    }
}

/// `TestSession.moveScreensAside()`: its state, and the change to NSScreen's getters.
private enum ScreensAside {
    /// Menus that track now.
    nonisolated(unsafe) static var menus = 0

    /// The middle of what each popover belongs to, on the screen.
    private static var anchors: [ObjectIdentifier: CGFloat] = [:]

    /// Notes where popovers open, and puts them there when they show and when they change their size.
    static func noteAnchors() {
        let selector = #selector(NSPopover.show(relativeTo:of:preferredEdge:))
        guard let method = class_getInstanceMethod(NSPopover.self, selector) else { return }
        typealias Show = @convention(c) (NSPopover, Selector, NSRect, NSView, NSRectEdge) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Show.self)
        let noted: @convention(block) (NSPopover, NSRect, NSView, NSRectEdge) -> Void = { popover, rect, view, edge in
            original(popover, selector, rect, view, edge)
            guard edge.rawValue % 2 == 1, let owner = view.window, let window = popover.contentViewController?.view.window else { return }
            anchors[ObjectIdentifier(window)] = owner.convertToScreen(view.convert(rect, to: nil)).midX
            place(window)
        }
        method_setImplementation(method, imp_implementationWithBlock(noted))
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                // (Windows post these on the main thread.)
                let window = note.object as? NSWindow
                MainActor.assumeIsolated { if let window { place(window) } }
            }
        }
    }

    private static func place(_ window: NSWindow) {
        guard let middle = anchors[ObjectIdentifier(window)], let room = NSScreen.main?.visibleFrame, window.frame.minX <= room.minX + 1 else { return }
        let x = min(max(middle - window.frame.width / 2, room.minX), room.maxX - window.frame.width)
        if x > window.frame.minX + 1 { window.setFrameOrigin(NSPoint(x: x, y: window.frame.minY)) }
    }

    /// NSScreen's `selector`, a getter of a rect, answers that rect moved right by `offset()`.
    static func shift(_ selector: Selector, by offset: @escaping () -> CGFloat) {
        guard let method = class_getInstanceMethod(NSScreen.self, selector) else { return }
        typealias Getter = @convention(c) (NSScreen, Selector) -> NSRect
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let moved: @convention(block) (NSScreen) -> NSRect = { screen in original(screen, selector).offsetBy(dx: offset(), dy: 0) }
        method_setImplementation(method, imp_implementationWithBlock(moved))
    }
}
#endif
