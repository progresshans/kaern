import SwiftUI

extension View {
    /// Where the debug driver finds this view (`driver.frames` in its dump, window points from the top left), by `name`.
    /// Nothing in a Release build.
    func debugFrame(_ name: String) -> some View {
        #if DEBUG
        modifier(DebugFrameModifier(name: name))
        #else
        self
        #endif
    }
}

#if DEBUG
/// The frames views report with `debugFrame(_:)`, for a check to click them.
@MainActor
final class DebugFrames {
    static let shared = DebugFrames()
    /// Each name's frame and the view that reported it. Two views can have one name for a moment: a file's Open button
    /// in Review's header appears before the same file's in All Files disappears.
    private var entries: [String: (owner: ObjectIdentifier, frame: CGRect)] = [:]
    var frames: [String: CGRect] { entries.mapValues(\.frame) }

    func set(_ name: String, _ frame: CGRect, by owner: AnyObject) { entries[name] = (ObjectIdentifier(owner), frame) }

    /// Forgets the name, unless another view has reported it since.
    func remove(_ name: String, by owner: AnyObject) {
        if entries[name]?.owner == ObjectIdentifier(owner) { entries[name] = nil }
    }
}

private struct DebugFrameModifier: ViewModifier {
    let name: String
    @State private var place = FramePlace()

    func body(content: Content) -> some View {
        content
            // `.global` is the window's content view, which fills the window (top-left origin).
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                place.frame = frame
                DebugFrames.shared.set(name, frame, by: place)
            }
            // Back where it was (its tab shows again): nothing moved, so nothing above ran.
            .onAppear { if let frame = place.frame { DebugFrames.shared.set(name, frame, by: place) } }
            .onDisappear { DebugFrames.shared.remove(name, by: place) }
    }
}
#endif
