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
    var frames: [String: CGRect] = [:]
}

private struct DebugFrameModifier: ViewModifier {
    let name: String
    @State private var place = FramePlace()

    func body(content: Content) -> some View {
        content
            // `.global` is the window's content view, which fills the window (top-left origin).
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                place.frame = frame
                DebugFrames.shared.frames[name] = frame
            }
            // Back where it was (its tab shows again): nothing moved, so nothing above ran.
            .onAppear { if let frame = place.frame { DebugFrames.shared.frames[name] = frame } }
            .onDisappear { DebugFrames.shared.frames[name] = nil }
    }
}
#endif
