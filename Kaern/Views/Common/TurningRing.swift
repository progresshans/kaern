import AppKit
import SwiftUI

/// An accent arc that turns on a ring, for as long as something runs. The system turns it (Core Animation): with an animation
/// of SwiftUI's each frame was Kaern's work, half a processor core for all the time a pull request's checks ran.
struct TurningRing: NSViewRepresentable {
    let lineWidth: CGFloat
    var ring = K.label3

    func makeNSView(context: Context) -> TurningRingView { TurningRingView() }

    func updateNSView(_ view: TurningRingView, context: Context) {
        view.lineWidth = lineWidth
        view.ringColor = NSColor(ring)
    }
}

final class TurningRingView: NSView {
    fileprivate var lineWidth: CGFloat = 2 { didSet { if lineWidth != oldValue { needsLayout = true } } }
    fileprivate var ringColor = NSColor.tertiaryLabelColor { didSet { if ringColor != oldValue { needsDisplay = true } } }
    private let ring = CAShapeLayer(), arc = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        for part in [ring, arc] {
            part.fillColor = nil
            layer?.addSublayer(part)
        }
        arc.strokeEnd = 0.25
        arc.lineCap = .round
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }

    /// The colors as the window's appearance has them (it's asked again when that changes).
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            ring.strokeColor = ringColor.cgColor
            arc.strokeColor = NSColor(K.accent).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for part in [ring, arc] {
            part.frame = bounds
            part.lineWidth = lineWidth
            part.path = CGPath(ellipseIn: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), transform: nil)
            part.contentsScale = window?.backingScaleFactor ?? 2
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            arc.removeAllAnimations()
            return
        }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        // Clockwise: up is up in a layer.
        turn.toValue = -2 * Double.pi
        turn.duration = 0.8
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        arc.add(turn, forKey: "turn")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
