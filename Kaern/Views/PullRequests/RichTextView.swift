import AppKit
import KaernKit
import SwiftUI

// MARK: - A text from GitHub, ready to show

/// A text from GitHub in the pieces it's drawn in. Made once, when the text is read.
///
/// Everything that is text (paragraphs, headings, lists, quotes, tables, code) goes into as few text views as possible, so
/// a selection can go from one paragraph into the next. What folds, or has a frame of its own, is a view between them.
nonisolated final class RenderedText: Sendable {
    indirect enum Piece: Sendable {
        case lines([RichBlock])
        /// Code too long to lay out as part of a text (a log).
        case longCode([String], language: String?)
        case details(summary: [RichRun], isOpen: Bool, [Piece])
        case alert(RichAlert, [Piece])
        case suggestion(removed: [String], added: [String])
        case excerpt(title: [RichRun], firstLine: Int?, lines: [String])
        /// A quote or a list with one of the above in it.
        case quote([Piece])
        case list(start: Int?, items: [(isDone: Bool?, pieces: [Piece])])
    }

    let html: String
    let pieces: [Piece]

    init(html: String, server: URL) {
        self.html = html
        pieces = Self.pieces(RichText(html: html, server: server).blocks)
    }

    /// How many lines of code one text view may have.
    private static let mostCodeLines = 60

    private static func pieces(_ blocks: [RichBlock]) -> [Piece] {
        var result: [Piece] = []
        var lines: [RichBlock] = []
        func endLines() {
            if !lines.isEmpty { result.append(.lines(lines)) }
            lines = []
        }
        for block in blocks {
            if isText(block) {
                lines.append(block)
                continue
            }
            endLines()
            switch block {
            case .code(let text, let language):
                result.append(.longCode(text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), language: language))
            case .details(let summary, let isOpen, let inside): result.append(.details(summary: summary, isOpen: isOpen, pieces(inside)))
            case .alert(let kind, let inside): result.append(.alert(kind, pieces(inside)))
            case .suggestion(let removed, let added): result.append(.suggestion(removed: removed, added: added))
            case .excerpt(let title, let firstLine, let lines): result.append(.excerpt(title: title, firstLine: firstLine, lines: lines))
            case .quote(let inside): result.append(.quote(pieces(inside)))
            case .list(let list): result.append(.list(start: list.start, items: list.items.map { ($0.isDone, pieces($0.blocks)) }))
            case .paragraph, .heading, .table, .rule: break
            }
        }
        endLines()
        return result
    }

    private static func isText(_ block: RichBlock) -> Bool {
        switch block {
        case .paragraph, .heading, .table, .rule: true
        case .code(let text, _): text.utf8.count { $0 == UInt8(ascii: "\n") } < mostCodeLines && text.utf8.count < 20_000
        case .quote(let inside): inside.allSatisfy(isText)
        case .list(let list): list.items.allSatisfy { $0.blocks.allSatisfy(isText) }
        case .details, .alert, .suggestion, .excerpt: false
        }
    }
}

/// Opens an address in a text: the page of the pull request it's on knows better places than the browser for some.
struct HostingLinks: Equatable {
    weak var page: OpenPullRequest?

    static func == (one: HostingLinks, other: HostingLinks) -> Bool { one.page === other.page }

    func callAsFunction(_ url: URL) {
        if let page { page.openLink(url) } else { OpenIn.openLink(url) }
    }
}

extension EnvironmentValues {
    @Entry var openHostingLink = HostingLinks()
}

/// A text from GitHub. As wide as its place.
struct RichTextView: View {
    let text: RenderedText
    /// The letters' color: quotes and the like are drawn in the second one.
    var isMuted = false

    var body: some View {
        RichPieces(pieces: text.pieces, isMuted: isMuted)
    }
}

private struct RichPieces: View {
    let pieces: [RenderedText.Piece]
    let isMuted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: z(10)) {
            ForEach(pieces.indices, id: \.self) { index in
                switch pieces[index] {
                case .lines(let blocks): RichLines(blocks: blocks, isMuted: isMuted)
                case .longCode(let lines, let language): LongCode(lines: lines, language: language)
                case .details(let summary, let isOpen, let inside): FoldedText(summary: summary, isOpen: isOpen, pieces: inside, isMuted: isMuted)
                case .alert(let kind, let inside): AlertText(kind: kind, pieces: inside)
                case .suggestion(let removed, let added): SuggestedChange(removed: removed, added: added)
                case .excerpt(let title, let firstLine, let lines): FileExcerpt(title: title, firstLine: firstLine, lines: lines)
                case .quote(let inside):
                    RichPieces(pieces: inside, isMuted: true)
                        .padding(.leading, z(13))
                        .overlay(alignment: .leading) { K.sepStrong.frame(width: z(3)) }
                case .list(let start, let items):
                    VStack(alignment: .leading, spacing: z(4)) {
                        ForEach(items.indices, id: \.self) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(items[item].isDone.map { $0 ? "☑" : "☐" } ?? start.map { "\($0 + item)." } ?? "•")
                                    .font(KFont.body)
                                    .foregroundStyle(K.label2)
                                    .frame(minWidth: z(16), alignment: .leading)
                                RichPieces(pieces: items[item].pieces, isMuted: isMuted)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - The parts with a frame

/// `<details>`: its first line, and the rest when it's open.
private struct FoldedText: View {
    let summary: [RichRun]
    @State var isOpen: Bool
    let pieces: [RenderedText.Piece]
    let isMuted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: z(8)) {
            Button { isOpen.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: z(6)) {
                    Icon(Icons.chevronDown, size: 10)
                        .foregroundStyle(K.label2)
                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                    Text(RichTextBuilder.plain(summary))
                        .lineSpacing(z(3))
                        .multilineTextAlignment(.leading)
                }
                .font(.system(size: z(13)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Folded")
            if isOpen { RichPieces(pieces: pieces, isMuted: isMuted).padding(.leading, z(16)) }
        }
    }
}

/// `> [!NOTE]`: a bar and a word in its color.
private struct AlertText: View {
    let kind: RichAlert
    let pieces: [RenderedText.Piece]

    private var color: Color {
        switch kind {
        case .note: K.accent
        case .tip: K.ok
        case .important: K.merged
        case .warning: K.warn
        case .caution: K.err
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: z(6)) {
            Text(kind.rawValue.capitalized)
                .font(.system(size: z(13), weight: .semibold))
                .foregroundStyle(color)
            RichPieces(pieces: pieces, isMuted: false)
        }
        .padding(.leading, z(13))
        .padding(.vertical, z(2))
        .overlay(alignment: .leading) { color.frame(width: z(3)) }
    }
}

/// Code in a frame, one line of it as wide as it is: it scrolls sideways.
private struct CodeFrame<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(K.emptyA))
            .overlay(RoundedRectangle(cornerRadius: z(6), style: .continuous).strokeBorder(K.sep, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: z(6), style: .continuous))
    }
}

/// A log or a long program: its first lines, and all of them in a box that scrolls.
private struct LongCode: View {
    let lines: [String]
    let language: String?
    @State private var showsAll = false

    private static let first = 20
    private static let boxHeight: CGFloat = 480

    var body: some View {
        let colors = RichTextBuilder.language(language)
        CodeFrame {
            if showsAll {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines.indices, id: \.self) { row($0, colors) }
                    }
                    .padding(.vertical, z(8))
                }
                .frame(height: z(Self.boxHeight))
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices.prefix(Self.first), id: \.self) { row($0, colors) }
                }
                .padding(.vertical, z(8))
            }
            Button { showsAll.toggle() } label: {
                Text(showsAll ? "Show Less" : "Show All \(lines.count.formatted()) Lines")
                    .font(.system(size: z(12), weight: .semibold))
                    .foregroundStyle(K.accentText)
                    .frame(maxWidth: .infinity)
                    .frame(height: z(28))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) { K.sep.frame(height: 1) }
        }
    }

    private func row(_ index: Int, _ colors: SyntaxLanguage?) -> some View {
        // Each line by itself: a log has no comments that go on, and a program this long is read somewhere else.
        Text(AttributedString(RichTextBuilder.code([lines[index]], colors, size: 12).first ?? NSAttributedString()))
            .lineLimit(1)
            .fixedSize()
            .frame(height: z(17))
            .padding(.horizontal, z(12))
    }
}

/// A change someone proposes for the lines a comment is on.
private struct SuggestedChange: View {
    let removed: [String]
    let added: [String]

    var body: some View {
        CodeFrame {
            Text("Suggested change")
                .font(.system(size: z(11.5), weight: .semibold))
                .foregroundStyle(K.label2)
                .padding(.horizontal, z(12))
                .frame(height: z(28))
            K.sep.frame(height: 1)
            ForEach(removed.indices, id: \.self) { line(removed[$0], "-") }
            ForEach(added.indices, id: \.self) { line(added[$0], "+") }
        }
    }

    private func line(_ text: String, _ sign: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(sign).foregroundStyle(sign == "+" ? K.add : K.del).frame(width: z(20))
            Text(text.isEmpty ? " " : text.replacing("\t", with: "    ")).foregroundStyle(K.code).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(KFont.mono)
        .padding(.horizontal, z(4))
        .padding(.vertical, z(1.5))
        .background(sign == "+" ? K.addBg : K.delBg)
    }
}

/// Lines of a file behind a link in a text.
private struct FileExcerpt: View {
    let title: [RichRun]
    let firstLine: Int?
    let lines: [String]
    @Environment(\.openHostingLink) private var open

    var body: some View {
        CodeFrame {
            Button { if let link = title.first?.link { open(link) } } label: {
                Text(title.plainText).font(.system(size: z(12), weight: .semibold)).foregroundStyle(K.accentText).lineLimit(1).truncationMode(.middle)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, z(12))
            .frame(height: z(28))
            K.sep.frame(height: 1)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: z(12)) {
                        if let firstLine {
                            Text(String(firstLine + index)).foregroundStyle(K.label3).frame(minWidth: z(28), alignment: .trailing)
                        }
                        Text(lines[index].isEmpty ? " " : lines[index].replacing("\t", with: "    ")).foregroundStyle(K.code)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(KFont.mono)
                    .padding(.vertical, z(1.5))
                }
            }
            .padding(.horizontal, z(8))
            .padding(.vertical, z(6))
        }
    }
}

// MARK: - The text itself

/// Blocks of text in one text view: it wraps to its width, can be selected from anywhere to anywhere, and its links open.
private struct RichLines: View {
    let blocks: [RichBlock]
    let isMuted: Bool
    @Environment(\.openHostingLink) private var open
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var builder = RichTextBuilder(isMuted: isMuted, isDark: scheme == .dark)
        let text = builder.build(blocks)
        RichTextRepresentable(text: text, open: open)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RichTextRepresentable: NSViewRepresentable {
    let text: NSAttributedString
    let open: HostingLinks

    func makeNSView(context: Context) -> RichTextNSView { RichTextNSView() }

    func updateNSView(_ view: RichTextNSView, context: Context) {
        view.open = open
        view.show(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: RichTextNSView, context: Context) -> CGSize? {
        // (Asked for its least and its ideal width as well, which a text that wraps doesn't have.)
        guard let width = proposal.width, width.isFinite, width >= 1 else { return CGSize(width: proposal.width == 0 ? 0 : z(300), height: z(19)) }
        return CGSize(width: width, height: view.height(for: width))
    }
}

/// Draws the plates behind code and keys in a line: with round corners, not as high as the line, and only as wide as the
/// words where they go on in the next line.
nonisolated private final class RichLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange shown: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: shown, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: shown, actualGlyphRange: nil)
        storage.enumerateAttribute(.richPlate, in: characters) { kind, range, _ in
            guard let kind = kind as? String else { return }
            enumerateLineFragments(forGlyphRange: glyphRange(forCharacterRange: range, actualCharacterRange: nil)) { _, _, _, line, _ in
                var piece = NSIntersectionRange(self.characterRange(forGlyphRange: line, actualGlyphRange: nil), range)
                // The space a line breaks at isn't there to see.
                while piece.length > 0, (storage.string as NSString).character(at: piece.upperBound - 1) == 0x20 { piece.length -= 1 }
                guard piece.length > 0 else { return }
                var rect = self.boundingRect(forGlyphRange: self.glyphRange(forCharacterRange: piece, actualCharacterRange: nil), in: container)
                    .offsetBy(dx: origin.x, dy: origin.y)
                rect.size.height = min(rect.height, z(17))
                self.drawPlate(rect, isKey: kind == "key")
            }
        }
    }

    private func drawPlate(_ rect: NSRect, isKey: Bool) {
        let path = NSBezierPath(roundedRect: isKey ? rect.insetBy(dx: 0.5, dy: 0.5) : rect, xRadius: z(4.5), yRadius: z(4.5))
        NSColor(isKey ? K.field : K.chip2).setFill()
        path.fill()
        if isKey {
            NSColor(K.sepStrong).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
}

private final class RichTextNSView: NSTextView, NSTextViewDelegate {
    var open = HostingLinks()
    private var shown: NSAttributedString?
    private var heights: [CGFloat: CGFloat] = [:]
    private let manager = RichLayoutManager()
    private let storage = NSTextStorage()

    init() {
        let container = NSTextContainer(size: NSSize(width: 100, height: RichTextNSView.endless))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 20), textContainer: container)
        isEditable = false
        isSelectable = true
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        displaysLinkToolTips = true
        container.widthTracksTextView = false
        linkTextAttributes = [.cursor: NSCursor.pointingHand]
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The tables in the text, whose columns go by its width.
    private var tables: [(table: FittedTable, range: NSRange)] = []
    private static let endless: CGFloat = 10_000_000
    private var fittedWidth: CGFloat = 0

    func show(_ text: NSAttributedString) {
        guard shown !== text else { return }
        shown = text
        heights = [:]
        tables = []
        fittedWidth = 0
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            for case let block as NSTextTableBlock in (value as? NSParagraphStyle)?.textBlocks ?? [] {
                guard let table = block.table as? FittedTable else { continue }
                if let at = tables.firstIndex(where: { $0.table === table }) {
                    tables[at].range = tables[at].range.union(range)
                } else {
                    tables.append((table, range))
                }
            }
        }
        storage.setAttributedString(text)
    }

    private var isSettingWidth = false

    private func setWidth(_ width: CGFloat) {
        isSettingWidth = true
        defer { isSettingWidth = false }
        if fittedWidth != width {
            fittedWidth = width
            for (table, range) in tables {
                table.fit(width)
                manager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            }
        }
        if let container = textContainer, container.size.width != width {
            container.size = NSSize(width: width, height: RichTextNSView.endless)
        }
    }

    /// How high the text is at `width`.
    func height(for width: CGFloat) -> CGFloat {
        if let height = heights[width] { return height }
        guard let container = textContainer else { return 0 }
        setWidth(width)
        manager.ensureLayout(for: container)
        let height = ceil(manager.usedRect(for: container).maxY - RichTextBuilder.leastSpace)
        heights[width] = height
        // Asked about another width than its own (a place that is only tried out): its lines go back to that one.
        if frame.width >= 1, frame.width != width { DispatchQueue.main.async { [weak self] in self?.fitWidth() } }
        return height
    }

    private func fitWidth() { if !isSettingWidth, frame.width >= 1 { setWidth(frame.width) } }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        // (A text view answers another width of its container with a size of its own.)
        fitWidth()
    }

    override func viewWillDraw() {
        fitWidth()
        super.viewWillDraw()
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)) { open(url) }
        return true
    }

    // What's selected stays so while another window is in front, and is gone once something else here has the keyboard.
    override func resignFirstResponder() -> Bool {
        let resigns = super.resignFirstResponder()
        if resigns { setSelectedRange(NSRange(location: 0, length: 0)) }
        return resigns
    }

    // MARK: Copying

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return super.writeSelection(to: pasteboard, type: type) }
        let text = storage.attributedSubstring(from: selectedRange())
        var words = ""
        text.enumerateAttribute(.richWords, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            words += value as? String ?? (text.string as NSString).substring(with: range)
        }
        return pasteboard.setString(words.replacing("\u{2028}", with: "\n"), forType: .string)
    }
}

// MARK: - Building it

nonisolated extension NSAttributedString.Key {
    /// There's a plate behind it: "code" or "key".
    static let richPlate = NSAttributedString.Key("KaernRichPlate")
    /// What stands for this when it's copied: a picture's words, "" for the room around code.
    static let richWords = NSAttributedString.Key("KaernRichWords")
}

/// A frame around paragraphs: a quote's bar, the plate behind code, a rule, or only the room at its left. (TextKit gives a
/// bare `NSTextBlock` only its first line; in a table of one cell every line has its place.)
nonisolated private final class FrameBlock: NSTextTableBlock {
    enum Look { case quote, code, rule, room }
    private let look: Look

    init(_ look: Look, indent: CGFloat) {
        self.look = look
        let table = NSTextTable()
        table.numberOfColumns = 1
        super.init(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
        setWidth(indent, type: .absoluteValueType, for: .margin, edge: .minX)
        switch look {
        case .quote:
            setWidth(z(13), type: .absoluteValueType, for: .padding, edge: .minX)
        case .code:
            for edge in [NSRectEdge.minX, .maxX] { setWidth(z(12), type: .absoluteValueType, for: .padding, edge: edge) }
            for edge in [NSRectEdge.minY, .maxY] { setWidth(z(8), type: .absoluteValueType, for: .padding, edge: edge) }
        case .rule, .room:
            break
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func drawBackground(withFrame outer: NSRect, in view: NSView?, characterRange range: NSRange, layoutManager: NSLayoutManager) {
        // The margin is in it.
        let indent = width(for: .margin, edge: .minX)
        let frame = NSRect(x: outer.minX + indent, y: outer.minY, width: outer.width - indent, height: outer.height)
        switch look {
        case .quote:
            NSColor(K.sepStrong).setFill()
            NSRect(x: frame.minX, y: frame.minY, width: z(3), height: frame.height).fill()
        case .code:
            let path = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: z(6), yRadius: z(6))
            NSColor(K.emptyA).setFill()
            path.fill()
            NSColor(K.sep).setStroke()
            path.lineWidth = 1
            path.stroke()
        case .rule:
            NSColor(K.sep).setFill()
            NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: 1).fill()
        case .room:
            break
        }
    }
}

/// A table whose columns are as wide as what's in them, or share the room when that's too much.
nonisolated private final class FittedTable: NSTextTable {
    /// What each column would take in one line, and its longest word.
    var ideal: [CGFloat] = []
    var least: [CGFloat] = []
    /// What the frames around the table take of the text's width.
    var outer: CGFloat = 0
    var cells: [NSTextTableBlock] = []
    static var padding: CGFloat { z(10) }

    /// Sets the columns for a text `width` wide.
    func fit(_ width: CGFloat) {
        let count = CGFloat(numberOfColumns)
        let room = max(width - outer - count * (2 * Self.padding) - count - 1, count)
        let wanted = ideal.reduce(0, +), needed = least.reduce(0, +)
        let columns: [CGFloat] = if wanted <= room {
            ideal
        } else if needed >= room {
            least.map { $0 * room / needed }
        } else {
            zip(ideal, least).map { $1 + (room - needed) * ($0 - $1) / (wanted - needed) }
        }
        for cell in cells { cell.setContentWidth(floor(columns[cell.startingColumn]), type: .absoluteValueType) }
    }
}

/// Turns blocks into one attributed string, at the size Kaern draws at.
struct RichTextBuilder {
    private struct Place {
        var indent: CGFloat = 0
        var blocks: [NSTextBlock] = []
        var isMuted = false
        /// The space above the next paragraph; none above the first one in a frame.
        var gap: CGFloat = 0
        var isInList = false
        /// What stands in front of the next paragraph (a list's mark), and how wide it is.
        var mark: NSAttributedString?
        var markWidth: CGFloat = 0
    }

    private let isMuted: Bool
    private let isDark: Bool
    private let size: CGFloat
    private var result = NSMutableAttributedString()

    init(isMuted: Bool, isDark: Bool, size: CGFloat = 13) {
        self.isMuted = isMuted
        self.isDark = isDark
        self.size = size
    }

    mutating func build(_ blocks: [RichBlock]) -> NSAttributedString {
        result = NSMutableAttributedString()
        var place = Place(isMuted: isMuted)
        add(blocks, &place)
        if (result.length > 0 ? result.attribute(.paragraphStyle, at: result.length - 1, effectiveRange: nil) as? NSParagraphStyle : nil)?.textBlocks.isEmpty == false {
            // A frame ends with the end of its last line. What comes after that is nothing to see.
            result.append(Self.space(Self.leastSpace, [], isLast: true))
        } else if result.length > 0 {
            result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1))
        }
        return result
    }

    fileprivate static let leastSpace: CGFloat = 0.5

    /// A line that is only so much room, before a frame (its own margins are lost where borders are shared).
    private static func space(_ height: CGFloat, _ blocks: [NSTextBlock], isLast: Bool = false) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = height
        style.maximumLineHeight = height
        style.textBlocks = blocks
        return NSAttributedString(string: isLast ? "\u{200B}" : "\n", attributes: [.font: NSFont.systemFont(ofSize: min(height, 1)), .paragraphStyle: style, .richWords: ""])
    }

    /// The room above a frame, and what's around it: the frames it's in, and the one that moves it to its place in a list.
    private mutating func open(_ place: inout Place) {
        if place.gap > 0 { result.append(Self.space(place.gap, place.blocks)) }
        place.gap = 0
        place.mark = nil
    }

    private mutating func add(_ blocks: [RichBlock], _ place: inout Place) {
        for block in blocks {
            switch block {
            case .paragraph(let runs):
                line(inline(runs, isMuted: place.isMuted), &place)
                place.gap = z(8)
            case .heading(let level, let runs):
                let points: CGFloat = [16, 14.5, 13.5, 13, 13, 13][min(max(level, 1), 6) - 1]
                if place.gap > 0 { place.gap = z(14) }
                line(inline(runs, size: points, isBold: true, isMuted: place.isMuted), &place)
                place.gap = z(6)
            case .code(let text, let language):
                code(text, language, &place)
            case .quote(let inside):
                quote(inside, &place)
            case .list(let list):
                if place.isInList { place.gap = min(place.gap, z(3)) }
                self.list(list, &place)
            case .table(let table):
                self.table(table, &place)
            case .rule:
                rule(&place)
            case .details, .alert, .suggestion, .excerpt:
                break   // They're views of their own (`RenderedText`).
            }
        }
    }

    // MARK: Lines

    private func style(_ place: Place) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = z(3)
        // A line of nothing but small letters is as high as the others.
        style.minimumLineHeight = z(ceil(size * 1.2))
        style.paragraphSpacingBefore = place.gap
        style.textBlocks = place.blocks
        style.firstLineHeadIndent = place.indent
        style.headIndent = place.indent + place.markWidth
        if place.markWidth > 0 { style.tabStops = [NSTextTab(textAlignment: .left, location: place.indent + place.markWidth)] }
        return style
    }

    private mutating func line(_ text: NSAttributedString, _ place: inout Place, alignment: NSTextAlignment = .natural) {
        let paragraph = NSMutableAttributedString()
        let style = style(place)
        style.alignment = alignment
        if let mark = place.mark {
            paragraph.append(mark)
            paragraph.append(NSAttributedString(string: "\t", attributes: [.font: NSFont.systemFont(ofSize: z(size))]))
            // The item's next paragraphs stand under its first one.
            place.mark = nil
            place.indent += place.markWidth
            place.markWidth = 0
        }
        paragraph.append(text)
        paragraph.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: z(size))]))
        paragraph.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: paragraph.length))
        result.append(paragraph)
    }

    private mutating func list(_ list: RichList, _ place: inout Place) {
        let color = NSColor(K.label2)
        let digits = list.start.map { String($0 + list.items.count - 1).count } ?? 0
        for (index, item) in list.items.enumerated() {
            var inside = place
            inside.isInList = true
            if index > 0 { inside.gap = z(3) }
            if let isDone = item.isDone {
                inside.mark = drawn(Self.taskBox(isDone, side: z(13)), at: NSPoint(x: 0, y: -z(2)), words: isDone ? "[x]" : "[ ]")
                inside.markWidth = z(21)
            } else if let start = list.start {
                inside.mark = NSAttributedString(string: "\(start + index).", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: z(size), weight: .regular), .foregroundColor: color,
                ])
                inside.markWidth = z(CGFloat(12 + 8 * max(digits, 1)))
            } else {
                inside.mark = drawn(Self.dot(z(4.5)), at: NSPoint(x: z(5), y: z(2.4)), words: "•")
                inside.markWidth = z(16)
            }
            if item.blocks.isEmpty { line(NSAttributedString(), &inside) } else { add(item.blocks, &inside) }
            place.gap = z(8)
        }
    }

    /// A mark that is drawn, standing in the line with its bottom left at `place`; `words` are copied for it.
    private func drawn(_ image: NSImage, at place: NSPoint, words: String) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: place.x, y: place.y, width: image.size.width, height: image.size.height)
        let mark = NSMutableAttributedString(attachment: attachment)
        mark.addAttributes([.richWords: words, .font: NSFont.systemFont(ofSize: z(size))], range: NSRange(location: 0, length: 1))
        return mark
    }

    private static func dot(_ side: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor(K.label2).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }

    private static func taskBox(_ isDone: Bool, side: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            let unit = side / 13
            let box = NSBezierPath(roundedRect: rect.insetBy(dx: isDone ? 0 : 0.65 * unit, dy: isDone ? 0 : 0.65 * unit), xRadius: 3.5 * unit, yRadius: 3.5 * unit)
            if isDone {
                NSColor(K.accent).setFill()
                box.fill()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: 3.4 * unit, y: 6.8 * unit))
                tick.line(to: NSPoint(x: 5.6 * unit, y: 9 * unit))
                tick.line(to: NSPoint(x: 9.7 * unit, y: 4.2 * unit))
                tick.lineWidth = 1.6 * unit
                tick.lineCapStyle = .round
                tick.lineJoinStyle = .round
                NSColor.white.setStroke()
                tick.stroke()
            } else {
                NSColor(K.label3).setStroke()
                box.lineWidth = 1.3 * unit
                box.stroke()
            }
            return true
        }
        image.accessibilityDescription = isDone ? "Done" : "To do"
        return image
    }

    // MARK: Frames

    /// What the frames around a paragraph take of the width.
    private func outer(_ place: Place) -> CGFloat {
        place.blocks.reduce(place.indent + place.markWidth) { sum, block in
            [NSTextBlock.Layer.margin, .padding].reduce(sum) { $0 + block.width(for: $1, edge: .minX) + block.width(for: $1, edge: .maxX) }
        }
    }

    private mutating func quote(_ inside: [RichBlock], _ place: inout Place) {
        open(&place)
        var quoted = Place(blocks: place.blocks + [FrameBlock(.quote, indent: place.indent + place.markWidth)], isMuted: true)
        add(inside, &quoted)
        place.gap = z(10)
    }

    private mutating func code(_ text: String, _ language: String?, _ place: inout Place) {
        open(&place)
        let style = NSMutableParagraphStyle()
        style.textBlocks = place.blocks + [FrameBlock(.code, indent: place.indent + place.markWidth)]
        style.lineSpacing = z(2)
        let lines = Self.code(text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), Self.language(language), size: 12)
        for line in lines {
            let row = NSMutableAttributedString(attributedString: line)
            row.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.monospacedSystemFont(ofSize: z(12), weight: .regular)]))
            row.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: row.length))
            result.append(row)
        }
        place.gap = z(10)
    }

    private mutating func table(_ table: RichTable, _ place: inout Place) {
        let grid = FittedTable()
        grid.numberOfColumns = table.alignments.count
        grid.collapsesBorders = true
        grid.layoutAlgorithm = .fixedLayoutAlgorithm
        grid.outer = outer(place)
        grid.ideal = Array(repeating: z(16), count: grid.numberOfColumns)
        grid.least = grid.ideal
        open(&place)
        let indent = place.indent + place.markWidth
        let around = place.blocks + (indent > 0 ? [FrameBlock(.room, indent: indent)] : [])
        let rows = (table.head.isEmpty ? [] : [table.head]) + table.rows
        for (row, cells) in rows.enumerated() {
            let isHead = row == 0 && !table.head.isEmpty
            for (column, runs) in cells.enumerated() {
                let cell = NSTextTableBlock(table: grid, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                for edge in [NSRectEdge.minX, .maxX] { cell.setWidth(FittedTable.padding, type: .absoluteValueType, for: .padding, edge: edge) }
                for edge in [NSRectEdge.minY, .maxY] { cell.setWidth(z(5), type: .absoluteValueType, for: .padding, edge: edge) }
                cell.setWidth(1, type: .absoluteValueType, for: .border)
                cell.setBorderColor(NSColor(K.sep))
                if isHead { cell.backgroundColor = NSColor(K.alt) }
                grid.cells.append(cell)
                let text = inline(runs, isBold: isHead, isMuted: place.isMuted)
                let (whole, word) = Self.widths(text)
                grid.ideal[column] = max(grid.ideal[column], whole)
                grid.least[column] = max(grid.least[column], min(word, z(160)))
                var inside = Place(blocks: around + [cell], isMuted: place.isMuted)
                let alignment: NSTextAlignment = switch table.alignments[column] {
                case .leading: .natural
                case .center: .center
                case .trailing: .right
                }
                line(text, &inside, alignment: alignment)
            }
        }
        place.gap = z(10)
    }

    /// How wide a cell's text is in one line (of the ones it's broken into), and its widest word.
    private static func widths(_ text: NSAttributedString) -> (whole: CGFloat, word: CGFloat) {
        let string = text.string as NSString
        var whole: CGFloat = 0, word: CGFloat = 0
        func each(_ separators: CharacterSet, _ range: NSRange, _ body: (NSRange) -> Void) {
            var start = range.location
            while start < range.upperBound {
                let found = string.rangeOfCharacter(from: separators, range: NSRange(location: start, length: range.upperBound - start))
                let end = found.location == NSNotFound ? range.upperBound : found.location
                if end > start { body(NSRange(location: start, length: end - start)) }
                start = end + 1
            }
        }
        each(CharacterSet(charactersIn: "\u{2028}"), NSRange(location: 0, length: string.length)) { line in
            whole = max(whole, ceil(text.attributedSubstring(from: line).size().width) + 1)
            each(CharacterSet(charactersIn: " "), line) { word = max(word, ceil(text.attributedSubstring(from: $0).size().width) + 1) }
        }
        return (whole, word)
    }

    private mutating func rule(_ place: inout Place) {
        if place.gap > 0 { place.gap = z(12) }
        open(&place)
        let style = NSMutableParagraphStyle()
        style.textBlocks = place.blocks + [FrameBlock(.rule, indent: place.indent + place.markWidth)]
        result.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: style]))
        place.gap = z(12)
    }

    // MARK: Runs

    private func inline(_ runs: [RichRun], size points: CGFloat? = nil, isBold: Bool = false, isMuted: Bool) -> NSAttributedString {
        let text = NSMutableAttributedString()
        let points = points ?? size
        let color = NSColor(isMuted ? K.label2 : K.label)
        for run in runs {
            var size = points
            if run.style.contains(.small) { size = run.style.contains(.raised) ? points * 0.75 : points * 0.87 }
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if run.style.contains(.raised) { attributes[.baselineOffset] = z(points * 0.32) }
            if run.style.contains(.strike) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = NSColor(K.accentText)
            }
            if let image = run.image {
                text.append(picture(image, words: run.text, line: size, attributes))
                continue
            }
            let isBold = isBold || run.style.contains(.bold)
            if run.style.contains(.code) || run.style.contains(.key) {
                attributes[.font] = Self.font(size * 0.885, isBold: isBold, isItalic: false, isMono: true)
                attributes[.richPlate] = run.style.contains(.key) ? "key" : "code"
                // A little room at both ends of the plate.
                var room = attributes
                room[.richWords] = ""
                room[.font] = NSFont.systemFont(ofSize: z(size))
                text.append(NSAttributedString(string: "\u{202F}", attributes: room))
                text.append(NSAttributedString(string: Self.kept(run.text), attributes: attributes))
                text.append(NSAttributedString(string: "\u{202F}", attributes: room))
                continue
            }
            if run.style.contains(.mention) {
                attributes[.font] = NSFont.systemFont(ofSize: z(size), weight: NSFont.Weight(rawValue: 0.35))
                attributes[.foregroundColor] = NSColor(K.accentText)
            } else {
                attributes[.font] = Self.font(size, isBold: isBold, isItalic: run.style.contains(.italic), isMono: false)
            }
            text.append(NSAttributedString(string: Self.kept(run.text), attributes: attributes))
        }
        return text
    }

    /// A line break in a paragraph isn't its end.
    private static func kept(_ text: String) -> String { text.replacing("\n", with: "\u{2028}") }

    private static func font(_ size: CGFloat, isBold: Bool, isItalic: Bool, isMono: Bool) -> NSFont {
        let font = isMono ? NSFont.monospacedSystemFont(ofSize: z(size), weight: isBold ? .semibold : .regular)
            : NSFont.systemFont(ofSize: z(size), weight: isBold ? .bold : .regular)
        return isItalic ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
    }

    private func picture(_ image: RichImage, words: String, line: CGFloat, _ attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let attachment = NSTextAttachment()
        let shown = HostingImages.shared.image(at: isDark ? image.darkURL ?? image.url : image.url)
        attachment.attachmentCell = PictureCell(image, shown: shown, words: words, line: z(line))
        let text = NSMutableAttributedString(attachment: attachment)
        text.addAttributes(attributes, range: NSRange(location: 0, length: 1))
        text.addAttribute(.richWords, value: words, range: NSRange(location: 0, length: 1))
        return text
    }

    /// A line of runs for SwiftUI's own text (what a fold is called): without pictures, plates and links.
    static func plain(_ runs: [RichRun]) -> AttributedString {
        runs.reduce(into: AttributedString()) { text, run in
            guard run.image == nil else { return }
            var part = AttributedString(run.text)
            var font = Font.system(size: z(run.style.contains(.code) ? 11.5 : 13), design: run.style.contains(.code) ? .monospaced : .default)
            if run.style.contains(.bold) { font = font.weight(.semibold) }
            if run.style.contains(.italic) { font = font.italic() }
            part.font = font
            text += part
        }
    }

    // MARK: Code

    /// The language of a block of code, by GitHub's name for it or an extension.
    static func language(_ name: String?) -> SyntaxLanguage? {
        guard UserDefaults.kaern.object(forKey: SettingsKey.diffSyntax) as? Bool ?? true, let name = name?.lowercased() else { return nil }
        let short = ["shell": "sh", "shell-session": "sh", "bash": "sh", "python": "py", "javascript": "js", "js": "js", "typescript": "ts", "ts": "ts", "tsx": "tsx", "json": "json",
                     "yaml": "yml", "ruby": "rb", "rust": "rs", "kotlin": "kt", "objc": "m", "objective-c": "m", "cs": "cs", "c++": "cpp", "markdown": "md", "gfm": "md",
                     "makefile": "mk", "perl": "pl", "dockerfile": "dockerfile", "html": "html", "xml": "xml", "basic": "html"]
        return SyntaxHighlighter.language(forPath: "code." + (short[name] ?? name))
    }

    /// Lines of code in their colors.
    static func code(_ lines: [String], _ language: SyntaxLanguage?, size: CGFloat) -> [NSAttributedString] {
        let font = NSFont.monospacedSystemFont(ofSize: z(size), weight: .regular)
        let spans = language.map { SyntaxHighlighter.highlight(lines, in: $0) }
        return lines.enumerated().map { index, line in
            let text = NSMutableAttributedString(string: line, attributes: [.font: font, .foregroundColor: NSColor(K.code)])
            for span in spans?[index] ?? [] {
                guard let start = line.index(line.startIndex, offsetBy: span.range.lowerBound, limitedBy: line.endIndex),
                      let end = line.index(line.startIndex, offsetBy: span.range.upperBound, limitedBy: line.endIndex) else { continue }
                text.addAttribute(.foregroundColor, value: NSColor(span.kind.color), range: NSRange(start ..< end, in: line))
            }
            return text
        }
    }
}

/// A picture in a line: at its own size or the one the text asks for, never wider than the line. Until it's here, a gray
/// plate with its words.
private final class PictureCell: NSTextAttachmentCell {
    private let shown: NSImage?
    private let words: NSAttributedString
    /// How high the letters around it are.
    private let line: CGFloat
    /// The size it wants.
    private let wanted: NSSize

    init(_ picture: RichImage, shown: NSImage?, words: String, line: CGFloat) {
        self.shown = shown
        self.words = NSAttributedString(string: words.isEmpty ? "Picture" : words, attributes: [.font: NSFont.systemFont(ofSize: line * 0.85), .foregroundColor: NSColor(K.label2)])
        self.line = line
        if let shown, shown.size.width > 0, shown.size.height > 0 {
            let ratio = shown.size.height / shown.size.width
            wanted = switch (picture.width, picture.height) {
            case (let width?, let height?) where abs(height / width - ratio) < 0.05: NSSize(width: z(width), height: z(height))
            case (let width?, _): NSSize(width: z(width), height: z(width) * ratio)
            case (nil, let height?): NSSize(width: z(height) / ratio, height: z(height))
            default: NSSize(width: z(shown.size.width), height: z(shown.size.height))
            }
        } else if let width = picture.width, let height = picture.height {
            // Its place is known before it's here.
            wanted = NSSize(width: z(width), height: z(height))
        } else {
            wanted = NSSize(width: ceil(self.words.size().width) + z(16), height: line * 1.5)
        }
        super.init(textCell: "")
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    nonisolated override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment fragment: NSRect, glyphPosition position: NSPoint, characterIndex: Int) -> NSRect {
        let room = max(fragment.width, 1)
        let size = wanted.width > room ? NSSize(width: room, height: wanted.height * room / wanted.width) : wanted
        // A small one stands in the line like a letter, its middle at the letters' middle.
        let descent = size.height < line * 2 ? (size.height - line * 0.75) / 2 : z(3)
        return NSRect(x: 0, y: -descent, width: size.width, height: size.height)
    }

    override func draw(withFrame frame: NSRect, in view: NSView?) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let shown {
            if frame.height >= line * 2 { NSBezierPath(roundedRect: frame, xRadius: z(6), yRadius: z(6)).addClip() }
            shown.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        } else {
            NSColor(K.chip2).setFill()
            NSBezierPath(roundedRect: frame, xRadius: z(5), yRadius: z(5)).fill()
            let height = words.size().height
            words.draw(with: NSRect(x: frame.minX + z(8), y: frame.midY - height / 2, width: max(frame.width - z(16), 0), height: height),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    override func draw(withFrame frame: NSRect, in view: NSView?, characterIndex: Int, layoutManager: NSLayoutManager) { draw(withFrame: frame, in: view) }
    override func wantsToTrackMouse() -> Bool { false }
}
