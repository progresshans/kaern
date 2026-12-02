import SwiftUI

/// Makes a view act as the label of a plain button without a `Button` around it: held down it dims as that label
/// does, letting go over it runs the action, letting go elsewhere doesn't, and disabled it is dimmed and takes no
/// press.
///
/// For buttons in lists that scroll. A `Button` takes part in the window's keyboard focus order, and each one that
/// comes into a lazy list or leaves it has SwiftUI work that order out again over every control in the window: a
/// diff of many small hunks spent a quarter of its scrolling on the hunks' buttons, All Files a quarter on the file
/// headers'. The price: these aren't stops of Full Keyboard Access's Tab. VoiceOver has them as buttons.
private struct PlainPress: ViewModifier {
    /// The view's size: the pointer has to be over it still when it's let go.
    let size: CGSize
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    /// The pointer is down on it, and still over it.
    @GestureState private var isPressed = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            // A plain button's label: three quarters while pressed, half when disabled.
            .opacity(isEnabled ? (isPressed ? 0.75 : 1) : 0.5)
            .gesture(press, isEnabled: isEnabled)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if isEnabled { action() } }
    }

    private var press: some Gesture {
        let bounds = CGRect(origin: .zero, size: size)
        return DragGesture(minimumDistance: 0)
            .updating($isPressed) { value, pressed, _ in pressed = bounds.contains(value.location) }
            .onEnded { value in
                if bounds.contains(value.location) { action() }
            }
    }
}

extension View {
    /// The view acts as a plain button's label (`PlainPress`). `size`: the view's own, for telling whether the
    /// pointer is still over it.
    func plainPress(size: CGSize, action: @escaping () -> Void) -> some View {
        modifier(PlainPress(size: size, action: action))
    }
}
