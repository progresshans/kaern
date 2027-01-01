import AppKit
import SwiftUI

/// `.thta`: a box for a text in Markdown. It grows with what's in it; ⌘↩ sends it and Esc leaves it.
struct ComposerField: View {
    let page: OpenPullRequest
    let box: OpenPullRequest.Box
    let written: WrittenText
    let placeholder: String
    var minHeight: CGFloat = 56
    /// From here on it scrolls (in a popover, which can't grow with it).
    var maxHeight: CGFloat?
    let send: () -> Void
    let leave: () -> Void
    @State private var isFocused = false
    @State private var height: CGFloat = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: z(6), style: .continuous)
        Group {
            if let maxHeight {
                ScrollView { editor }.frame(height: min(max(height, z(minHeight)), z(maxHeight)))
            } else {
                editor
            }
        }
        .background(shape.fill(K.field))
        .overlay(shape.strokeBorder(isFocused ? K.accent : K.sepStrong, lineWidth: isFocused ? 1 : 0.5).allowsHitTesting(false))
        .background {
            if isFocused { RoundedRectangle(cornerRadius: z(9), style: .continuous).fill(K.accentSoft).padding(-z(3)) }
        }
        .opacity(page.isSending(box) ? 0.6 : 1)
    }

    private var editor: some View {
        MarkdownEditor(written: written, isFocused: $isFocused, label: placeholder, minHeight: z(minHeight), isEditable: !page.isSending(box),
                       wantsFocus: page.wantsFocus == box, gotFocus: { if page.wantsFocus == box { page.wantsFocus = nil } }, send: send, leave: leave)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: .topLeading) {
                if written.isEmpty {
                    Text(placeholder)
                        .font(.system(size: z(13)))
                        .foregroundStyle(K.label2)
                        .lineLimit(1)
                        .padding(.horizontal, z(9))
                        .frame(height: z(32))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// The text view of a box. SwiftUI's `TextEditor` scrolls inside instead of growing, and turns quotes and dashes in code into
/// typographic ones.
private struct MarkdownEditor: NSViewRepresentable {
    let written: WrittenText
    /// Another one asks for its size again.
    @State private var lines = 0
    @Binding var isFocused: Bool
    let label: String
    let minHeight: CGFloat
    let isEditable: Bool
    let wantsFocus: Bool
    let gotFocus: () -> Void
    let send: () -> Void
    let leave: () -> Void

    func makeNSView(context: Context) -> MarkdownTextView { MarkdownTextView() }

    func updateNSView(_ view: MarkdownTextView, context: Context) {
        _ = lines
        view.grew = { lines += 1 }
        view.focusChanged = { isFocused = $0 }
        view.gotFocus = gotFocus
        view.send = send
        view.leave = leave
        view.isEditable = isEditable
        view.setAccessibilityLabel(label)
        view.style(size: z(13), line: z(18), inset: NSSize(width: z(9), height: z(7)))
        view.bind(to: written)
        if wantsFocus { view.takeFocus() }
    }

    static func dismantleNSView(_ view: MarkdownTextView, coordinator: ()) {
        view.bind(to: nil)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: MarkdownTextView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 300
        return CGSize(width: width, height: max(minHeight, view.height(for: width)))
    }
}

final class MarkdownTextView: NSTextView, NSTextViewDelegate, WrittenTextBox {
    private var written: WrittenText?
    private var version = 0
    /// Another height is right for what's in it now.
    var grew: () -> Void = {}
    private var lastHeight: CGFloat = 0
    var focusChanged: (Bool) -> Void = { _ in }
    var gotFocus: () -> Void = {}
    var send: () -> Void = {}
    var leave: () -> Void = {}
    private var wantsFocus = false
    /// What changes now isn't typed.
    private var isShowing = false
    private let undo = UndoManager()
    private static let endless: CGFloat = 10_000_000

    init() {
        let container = NSTextContainer(size: NSSize(width: 100, height: Self.endless))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        let manager = NSLayoutManager(), storage = NSTextStorage()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        self.storage = storage
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 20), textContainer: container)
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        drawsBackground = false
        usesFontPanel = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        // The text is Markdown with code in it: "…", --, and what's typed stay what they are.
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        textColor = NSColor(K.label)
        insertionPointColor = NSColor(K.accent)
        delegate = self
    }

    /// (A text view made of parts doesn't keep its storage.)
    private let storage: NSTextStorage

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Its text

    func bind(to editor: WrittenText?) {
        guard written !== editor else { return }
        written?.leave(self)
        // Reuse can bind this view to a different draft with identical words.
        // The old input method and undo manager still belong to the previous draft.
        if hasMarkedText() {
            isShowing = true
            endMarkedText()
            isShowing = false
        }
        written = editor
        undo.removeAllActions()
        if let editor { show(editor.attach(self)) }
    }

    /// The originating editor already has the words. Only advance its version so its
    /// selection, undo history and any syllable being composed stay untouched.
    @discardableResult
    private func show(_ update: WrittenText.Update) -> Bool {
        version = update.version
        guard string != update.text else { return false }
        isShowing = true
        defer { isShowing = false }
        endMarkedText()
        string = update.text
        undo.removeAllActions()
        setSelectedRange(NSRange(location: (update.text as NSString).length, length: 0))
        return true
    }

    func style(size: CGFloat, line: CGFloat, inset: NSSize) {
        guard font?.pointSize != size || textContainerInset != inset else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = line
        paragraph.maximumLineHeight = line
        defaultParagraphStyle = paragraph
        font = .systemFont(ofSize: size)
        textContainerInset = inset
        typingAttributes = [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: paragraph, .foregroundColor: NSColor(K.label)]
        if storage.length > 0 { storage.setAttributes(typingAttributes, range: NSRange(location: 0, length: storage.length)) }
    }

    override func didChangeText() {
        super.didChangeText()
        guard !isShowing else { return }
        written?.typed(string, replacing: version, in: self)
        askForRoom()
    }

    func follow(_ update: WrittenText.Update) {
        if show(update) { askForRoom() }
    }

    private func askForRoom() {
        let before = lastHeight
        if frame.width >= 1, height(for: frame.width) != before { grew() }
    }

    /// How high it is at `width`, with the room around its text.
    func height(for width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layoutManager else { return 0 }
        let inner = max(1, width - textContainerInset.width * 2)
        if container.size.width != inner { container.size = NSSize(width: inner, height: Self.endless) }
        layoutManager.ensureLayout(for: container)
        // (An empty last line is not in the used rect.)
        let end = max(layoutManager.usedRect(for: container).maxY, layoutManager.extraLineFragmentRect.maxY)
        lastHeight = ceil(end) + textContainerInset.height * 2
        return lastHeight
    }

    // MARK: The keyboard

    func takeFocus() {
        wantsFocus = true
        // Not while SwiftUI updates its views.
        DispatchQueue.main.async { [weak self] in self?.focusIfWanted() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus { takeFocus() }
    }

    private func focusIfWanted() {
        guard wantsFocus, let window else { return }
        wantsFocus = false
        window.makeFirstResponder(self)
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
        gotFocus()
    }

    override func becomeFirstResponder() -> Bool {
        let becomes = super.becomeFirstResponder()
        if becomes { DispatchQueue.main.async { [weak self] in self?.tellFocus() } }
        return becomes
    }

    override func resignFirstResponder() -> Bool {
        let resigns = super.resignFirstResponder()
        if resigns { DispatchQueue.main.async { [weak self] in self?.tellFocus() } }
        return resigns
    }

    private func tellFocus() { focusChanged(window?.firstResponder === self) }

    /// ⌘↩ comes here before the menu bar has it (Repository › Commit).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isSend(event), window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        sendText()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if isSend(event) {
            sendText()
        } else if event.keyCode == 53, !hasMarkedText() {
            // (While a word is being put together, Esc is the input method's.)
            leave()
        } else {
            super.keyDown(with: event)
        }
    }

    private func isSend(_ event: NSEvent) -> Bool {
        (event.keyCode == 36 || event.keyCode == 76)
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock]) == .command
    }

    private func sendText() {
        finishTyping()
        if isEditable { send() }
    }

    /// Takes a syllable that's still being put together as it is, so the input method doesn't put it into the empty box after.
    private func finishTyping() {
        guard hasMarkedText() else { return }
        endMarkedText()
        written?.typed(string, replacing: version, in: self)
    }

    private func endMarkedText() {
        guard hasMarkedText() else { return }
        unmarkText()
        inputContext?.discardMarkedText()
    }

    /// Its own steps for ⌘Z, which go when the box does.
    override var undoManager: UndoManager? { undo }
    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    // MARK: Text only

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
}
