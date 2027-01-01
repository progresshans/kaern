import Foundation

// MARK: - Model

/// A text from GitHub (a description, a comment) as blocks to draw: read from the HTML GitHub makes of it, so tables,
/// folded parts, mentions and references are what they are there, without rendering Markdown a second way.
public struct RichText: Sendable, Hashable {
    public var blocks: [RichBlock]

    public init(blocks: [RichBlock]) {
        self.blocks = blocks
    }

    public var isEmpty: Bool { blocks.isEmpty }
}

public indirect enum RichBlock: Sendable, Hashable {
    case paragraph([RichRun])
    /// Levels 1 to 6.
    case heading(Int, [RichRun])
    /// `language`: GitHub's name for it ("swift", "shell", "diff").
    case code(String, language: String?)
    case quote([RichBlock])
    /// `> [!NOTE]` and its kind.
    case alert(RichAlert, [RichBlock])
    case list(RichList)
    case table(RichTable)
    case details(summary: [RichRun], isOpen: Bool, [RichBlock])
    /// A change someone proposes for the lines the comment is on.
    case suggestion(removed: [String], added: [String])
    /// Lines of a file behind a link, which GitHub shows with it.
    case excerpt(title: [RichRun], firstLine: Int?, lines: [String])
    case rule
}

public enum RichAlert: String, Sendable, Hashable {
    case note, tip, important, warning, caution
}

public struct RichList: Sendable, Hashable {
    public struct Item: Sendable, Hashable {
        /// A task's box: ticked or not. `nil`: no task.
        public var isDone: Bool?
        public var blocks: [RichBlock]

        public init(isDone: Bool? = nil, blocks: [RichBlock]) {
            self.isDone = isDone
            self.blocks = blocks
        }
    }

    /// The first number; `nil`: bullets.
    public var start: Int?
    public var items: [Item]

    public init(start: Int? = nil, items: [Item]) {
        self.start = start
        self.items = items
    }
}

public struct RichTable: Sendable, Hashable {
    public enum Alignment: String, Sendable, Hashable { case leading, center, trailing }

    /// Empty: a table without a head.
    public var head: [[RichRun]]
    public var rows: [[[RichRun]]]
    public var alignments: [Alignment]

    public init(head: [[RichRun]], rows: [[[RichRun]]], alignments: [Alignment]) {
        self.head = head
        self.rows = rows
        self.alignments = alignments
    }
}

/// A stretch of a line in one style, or a picture in it.
public struct RichRun: Sendable, Hashable {
    public struct Style: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let bold = Style(rawValue: 1), italic = Style(rawValue: 2), code = Style(rawValue: 4), strike = Style(rawValue: 8)
        public static let small = Style(rawValue: 16), raised = Style(rawValue: 32), key = Style(rawValue: 64)
        /// A person or a team ("@minji-park").
        public static let mention = Style(rawValue: 128)
    }

    public var text: String
    public var style: Style
    public var link: URL?
    /// A picture in the line; `text` is what it shows, in words.
    public var image: RichImage?

    public init(_ text: String, style: Style = [], link: URL? = nil, image: RichImage? = nil) {
        self.text = text
        self.style = style
        self.link = link
        self.image = image
    }
}

public struct RichImage: Sendable, Hashable {
    public var url: URL
    /// The one for the dark appearance, when there is another.
    public var darkURL: URL?
    /// The size the text asks for.
    public var width: Double?
    public var height: Double?

    public init(url: URL, darkURL: URL? = nil, width: Double? = nil, height: Double? = nil) {
        self.url = url
        self.darkURL = darkURL
        self.width = width
        self.height = height
    }
}

extension Sequence<RichRun> {
    /// The words, without their styles.
    public var plainText: String { map(\.text).joined() }
}

// MARK: - From HTML

extension RichText {
    /// `server`: where links that name none lead ("https://github.com").
    public init(html: String, server: URL = URL(string: "https://github.com")!) {
        var reader = RichTextReader(server: server)
        self.init(blocks: reader.blocks(in: HTMLNode.parse(html)))
    }
}

/// The part of HTML GitHub's answers have: elements that are closed again, attributes in quotes, a few entities. It's
/// cleaned up by GitHub before; anything unexpected is read as the text in it.
indirect enum HTMLNode {
    case text(String)
    case element(String, [String: String], [HTMLNode])

    private static let empty: Set<String> = ["br", "img", "hr", "input", "source", "wbr", "path", "circle", "link", "meta", "col", "area", "embed", "track"]
    /// Icons and code: nothing to read in there.
    private static let skipped: Set<String> = ["svg", "style", "script", "template"]
    /// Deeper than any text is. What's nested further is read as if it weren't: a comment can't use up a background
    /// thread's stack (512 KB).
    private static let deepest = 48

    static func parse(_ html: String) -> [HTMLNode] {
        var stack: [(name: String, attributes: [String: String], children: [HTMLNode])] = [("", [:], [])]
        let bytes = Array(html.utf8)
        var at = 0
        var textStart = 0

        func flushText(to end: Int) {
            guard end > textStart else { return }
            stack[stack.count - 1].children.append(.text(decode(bytes[textStart ..< end])))
        }
        func close() {
            let done = stack.removeLast()
            stack[stack.count - 1].children.append(.element(done.name, done.attributes, skipped.contains(done.name) ? [] : done.children))
        }

        while at < bytes.count {
            guard bytes[at] == UInt8(ascii: "<"), at + 1 < bytes.count else {
                at += 1
                continue
            }
            let next = bytes[at + 1]
            if next == UInt8(ascii: "!") {
                // <!-- … --> (or a doctype): nothing to show.
                flushText(to: at)
                let isComment = at + 3 < bytes.count && bytes[at + 2] == UInt8(ascii: "-") && bytes[at + 3] == UInt8(ascii: "-")
                at = isComment ? end(of: "-->", in: bytes, from: at + 4) : end(of: ">", in: bytes, from: at + 2)
                textStart = at
                continue
            }
            let closes = next == UInt8(ascii: "/")
            var position = at + (closes ? 2 : 1)
            let nameStart = position
            while position < bytes.count, isName(bytes[position]) { position += 1 }
            guard position > nameStart else {
                at += 1   // A lone "<".
                continue
            }
            flushText(to: at)
            let name = String(decoding: bytes[nameStart ..< position], as: UTF8.self).lowercased()
            let (attributes, end, closesItself) = readAttributes(bytes, from: position)
            at = end
            textStart = at
            if closes {
                // What was left open inside ends with it; an end without a beginning is nothing.
                if let open = stack.lastIndex(where: { $0.name == name }), open > 0 {
                    while stack.count > open { close() }
                }
            } else if closesItself || empty.contains(name) || stack.count > deepest {
                stack[stack.count - 1].children.append(.element(name, attributes, []))
            } else {
                stack.append((name, attributes, []))
            }
        }
        flushText(to: bytes.count)
        while stack.count > 1 { close() }
        return stack[0].children
    }

    private static func isName(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains(byte)
            || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ":")
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9 ... 13).contains(byte) }

    private static func end(of text: StaticString, in bytes: [UInt8], from start: Int) -> Int {
        let wanted = text.withUTF8Buffer(Array.init)
        var at = start
        while at + wanted.count <= bytes.count {
            if bytes[at] == wanted[0], bytes[at ..< at + wanted.count].elementsEqual(wanted) { return at + wanted.count }
            at += 1
        }
        return bytes.count
    }

    /// The attributes of a tag from the end of its name, where the tag ends, and whether it closes itself ("<br/>").
    private static func readAttributes(_ bytes: [UInt8], from start: Int) -> ([String: String], end: Int, closesItself: Bool) {
        var attributes: [String: String] = [:]
        var at = start
        while at < bytes.count {
            while at < bytes.count, isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count else { break }
            if bytes[at] == UInt8(ascii: ">") { return (attributes, at + 1, false) }
            if bytes[at] == UInt8(ascii: "/") {
                if at + 1 < bytes.count, bytes[at + 1] == UInt8(ascii: ">") { return (attributes, at + 2, true) }
                at += 1
                continue
            }
            let nameStart = at
            while at < bytes.count, !isSpace(bytes[at]), bytes[at] != UInt8(ascii: "="), bytes[at] != UInt8(ascii: ">"), bytes[at] != UInt8(ascii: "/") { at += 1 }
            guard at > nameStart else {
                at += 1
                continue
            }
            let name = String(decoding: bytes[nameStart ..< at], as: UTF8.self).lowercased()
            while at < bytes.count, isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count, bytes[at] == UInt8(ascii: "=") else {
                attributes[name] = ""
                continue
            }
            at += 1
            while at < bytes.count, isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count else { break }
            if bytes[at] == UInt8(ascii: "\"") || bytes[at] == UInt8(ascii: "'") {
                let quote = bytes[at]
                let valueStart = at + 1
                at = valueStart
                while at < bytes.count, bytes[at] != quote { at += 1 }
                attributes[name] = decode(bytes[valueStart ..< min(at, bytes.count)])
                at += 1
            } else {
                let valueStart = at
                while at < bytes.count, !isSpace(bytes[at]), bytes[at] != UInt8(ascii: ">") { at += 1 }
                attributes[name] = decode(bytes[valueStart ..< at])
            }
        }
        return (attributes, bytes.count, false)
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "©", "reg": "®", "trade": "™", "hellip": "…",
        "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "times": "×",
        "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "laquo": "«", "raquo": "»", "deg": "°", "zwj": "\u{200D}", "zwnj": "\u{200C}",
    ]

    private static func decode(_ bytes: ArraySlice<UInt8>) -> String {
        let raw = String(decoding: bytes, as: UTF8.self)
        guard bytes.contains(UInt8(ascii: "&")) else { return raw }
        var result = ""
        var rest = raw[...]
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            let after = rest.index(after: start)
            guard let end = rest[after...].prefix(12).firstIndex(of: ";") else {
                result.append("&")
                rest = rest[after...]
                continue
            }
            let name = rest[after ..< end]
            if name.hasPrefix("#") {
                let digits = name.dropFirst()
                let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                result += code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "&\(name);"
            } else {
                result += entities[String(name)] ?? "&\(name);"
            }
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }

    // MARK: Looking into a node

    var name: String {
        if case .element(let name, _, _) = self { name } else { "" }
    }

    func has(class wanted: String) -> Bool {
        guard case .element(_, let attributes, _) = self else { return false }
        return attributes["class"]?.split(separator: " ").contains { $0 == wanted } ?? false
    }

    subscript(attribute: String) -> String? {
        if case .element(_, let attributes, _) = self { attributes[attribute] } else { nil }
    }

    var children: [HTMLNode] {
        if case .element(_, _, let children) = self { children } else { [] }
    }

    /// Every text in it as it's written, line breaks included.
    var rawText: String {
        switch self {
        case .text(let text): text
        case .element("br", _, _): "\n"
        case .element(_, _, let children): children.map(\.rawText).joined()
        }
    }

    /// The first element that `matches` in it (itself included), and all of them.
    func first(_ matches: (HTMLNode) -> Bool) -> HTMLNode? {
        guard case .element = self else { return nil }
        if matches(self) { return self }
        for child in children { if let found = child.first(matches) { return found } }
        return nil
    }

    func all(_ matches: (HTMLNode) -> Bool) -> [HTMLNode] {
        guard case .element = self else { return [] }
        return matches(self) ? [self] : children.flatMap { $0.all(matches) }
    }
}

/// Turns elements into blocks.
private struct RichTextReader {
    let server: URL

    private static let blockNames: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "pre", "blockquote", "table", "details", "hr", "section", "article", "center",
        "figure", "video", "dl", "markdown-accessiblity-table", "markdown-accessibility-table",
    ]

    func isBlock(_ node: HTMLNode) -> Bool { Self.blockNames.contains(node.name) }

    /// The blocks of some nodes: runs of text and inline elements between blocks are paragraphs of their own.
    mutating func blocks(in nodes: [HTMLNode]) -> [RichBlock] {
        var result: [RichBlock] = []
        var line: [HTMLNode] = []
        func paragraph() -> [RichRun] { runs(of: line) }
        for node in nodes {
            guard isBlock(node) else {
                line.append(node)
                continue
            }
            let before = paragraph()
            if !before.isEmpty { result.append(.paragraph(before)) }
            line = []
            result += block(node)
        }
        let last = paragraph()
        if !last.isEmpty { result.append(.paragraph(last)) }
        return result
    }

    private mutating func block(_ node: HTMLNode) -> [RichBlock] {
        switch node.name {
        case "p":
            // A paragraph with a block in it (GitHub's own templates have some) is read as what's in it.
            if node.children.contains(where: isBlock) { return blocks(in: node.children) }
            let runs = runs(of: node.children)
            return runs.isEmpty ? [] : [.paragraph(runs)]
        case "h1", "h2", "h3", "h4", "h5", "h6":
            // "Footnotes" is there for screen readers, over the list that says it by itself.
            if node.has(class: "sr-only") { return [.rule] }
            let runs = runs(of: node.children)
            return runs.isEmpty ? [] : [.heading(Int(node.name.dropFirst()) ?? 3, runs)]
        case "hr":
            return [.rule]
        case "pre":
            return [code(node, language: nil)]
        case "blockquote":
            let inside = blocks(in: node.children)
            return inside.isEmpty ? [] : [.quote(inside)]
        case "ul", "ol":
            return [list(node)]
        case "li":
            return blocks(in: node.children)
        case "table":
            return table(node).map { [.table($0)] } ?? []
        case "details":
            return [details(node)]
        case "video":
            guard let link = url(node["src"]) else { return [] }
            return [.paragraph([RichRun("Open the video", link: link)])]
        case "div":
            return div(node)
        default:
            return blocks(in: node.children)
        }
    }

    private mutating func div(_ node: HTMLNode) -> [RichBlock] {
        if node.has(class: "markdown-alert") {
            let kind = [RichAlert.note, .tip, .important, .warning, .caution].first { node.has(class: "markdown-alert-" + $0.rawValue) } ?? .note
            return [.alert(kind, blocks(in: node.children.filter { !$0.has(class: "markdown-alert-title") }))]
        }
        if node.has(class: "js-suggested-changes-blob") {
            func lines(_ kind: String) -> [String] { node.all { $0.has(class: "js-blob-code-" + kind) }.map(\.rawText) }
            return [.suggestion(removed: lines("deletion"), added: lines("addition"))]
        }
        if let pre = node.children.first(where: { $0.name == "pre" }), node.has(class: "highlight") || node.has(class: "snippet-clipboard-content") {
            // class="highlight highlight-source-swift": the language, but for the word before it.
            let language = node["class"]?.split(separator: " ").first { $0.hasPrefix("highlight-") }
                .map { $0.dropFirst("highlight-".count) }.map { $0.hasPrefix("source-") || $0.hasPrefix("text-") ? $0.split(separator: "-").dropFirst().joined(separator: "-") : String($0) }
            return [code(pre, language: language)]
        }
        // A link to lines of a file, with the lines.
        let numbered = node.all { $0.has(class: "js-file-line") }
        if !numbered.isEmpty, node.has(class: "border") || node.has(class: "Box") {
            let title = node.first { $0.name == "a" }.map { runs(of: [$0]) } ?? []
            let first = node.first { $0.has(class: "blob-num") }?["data-line-number"].flatMap { Int($0) }
            return [.excerpt(title: title, firstLine: first, lines: numbered.map { $0.rawText.trimmingSuffix(while: \.isWhitespace) })]
        }
        return blocks(in: node.children)
    }

    private func code(_ pre: HTMLNode, language: String?) -> RichBlock {
        var text = pre.rawText
        if text.hasSuffix("\n") { text.removeLast() }
        return .code(text, language: language)
    }

    private mutating func list(_ node: HTMLNode) -> RichBlock {
        var items: [RichList.Item] = []
        for child in node.children where child.name == "li" {
            // A task's box comes first, in the item or in its first paragraph.
            let box = child.children.first { if case .text(let text) = $0 { !text.allSatisfy(\.isWhitespace) } else { true } }
                .flatMap { $0.name == "p" ? $0.children.first { $0.name == "input" } : $0 }
            let isTask = box?.name == "input" && box?["type"] == "checkbox"
            items.append(RichList.Item(isDone: isTask ? box?["checked"] != nil : nil, blocks: blocks(in: child.children)))
        }
        return .list(RichList(start: node.name == "ol" ? node["start"].flatMap { Int($0) } ?? 1 : nil, items: items))
    }

    private mutating func table(_ node: HTMLNode) -> RichTable? {
        let rows = node.all { $0.name == "tr" }
        guard !rows.isEmpty else { return nil }
        func cells(_ row: HTMLNode) -> [HTMLNode] { row.children.filter { $0.name == "th" || $0.name == "td" } }
        func content(_ cell: HTMLNode) -> [RichRun] { cellRuns(cell.children) }
        let hasHead = cells(rows[0]).allSatisfy { $0.name == "th" }
        let columns = rows.map { cells($0).count }.max() ?? 0
        guard columns > 0 else { return nil }
        func filled(_ row: [[RichRun]]) -> [[RichRun]] { row + Array(repeating: [], count: columns - row.count) }
        let alignments = cells(rows[0]).map { cell -> RichTable.Alignment in
            switch cell["align"] {
            case "center": .center
            case "right": .trailing
            default: .leading
            }
        }
        return RichTable(head: hasHead ? filled(cells(rows[0]).map(content)) : [],
                         rows: rows.dropFirst(hasHead ? 1 : 0).map { filled(cells($0).map(content)) },
                         alignments: alignments + Array(repeating: .leading, count: columns - alignments.count))
    }

    /// A cell on its lines: blocks in it (a list, written as HTML) are lines too.
    private mutating func cellRuns(_ nodes: [HTMLNode]) -> [RichRun] {
        guard nodes.contains(where: isBlock) else { return runs(of: nodes) }
        var result: [RichRun] = []
        for block in blocks(in: nodes) {
            let line: [RichRun] = switch block {
            case .paragraph(let runs), .heading(_, let runs): runs
            case .code(let text, _): [RichRun(text, style: .code)]
            case .list(let list): list.items.enumerated().flatMap { index, item -> [RichRun] in
                let text = item.blocks.flatMap { block -> [RichRun] in if case .paragraph(let runs) = block { runs } else { [] } }
                return [RichRun((index > 0 ? "\n" : "") + "• ")] + text
            }
            default: []
            }
            if !line.isEmpty { result += (result.isEmpty ? [] : [RichRun("\n")]) + line }
        }
        return result
    }

    private mutating func details(_ node: HTMLNode) -> RichBlock {
        let summary = node.children.first { $0.name == "summary" }
        var title = summary.map { runs(of: $0.children.flatMap { isBlock($0) ? $0.children : [$0] }) } ?? []
        if title.isEmpty { title = [RichRun("Details")] }
        return .details(summary: title, isOpen: node["open"] != nil, blocks(in: node.children.filter { $0.name != "summary" }))
    }

    // MARK: Lines

    /// The runs of inline nodes: white space as HTML reads it (one space, none at the ends of a line), except in code, where every
    /// space is one.
    private func runs(of nodes: [HTMLNode]) -> [RichRun] {
        var result: [RichRun] = []
        for node in nodes { add(node, style: [], link: nil, to: &result) }
        // Neighbors in one style are one run, and no line begins or ends with a space.
        func isProse(_ run: RichRun) -> Bool { run.image == nil && !run.style.contains(.code) }
        var merged: [RichRun] = []
        for var run in result {
            if run.image == nil {
                let atStart = merged.last.map { $0.image == nil && $0.text.hasSuffix("\n") } ?? true
                if isProse(run), atStart || merged.last.map({ isProse($0) && $0.text.hasSuffix(" ") }) == true { run.text = String(run.text.drop { $0 == " " }) }
                if run.text.hasPrefix("\n"), let last = merged.last, isProse(last) {
                    merged[merged.count - 1].text = last.text.trimmingSuffix { $0 == " " }
                }
                guard !run.text.isEmpty else { continue }
            }
            if let last = merged.last, last.image == nil, run.image == nil, last.style == run.style, last.link == run.link {
                merged[merged.count - 1].text += run.text
            } else {
                merged.append(run)
            }
        }
        while let last = merged.last, isProse(last) {
            let text = last.text.trimmingSuffix { $0 == " " || $0 == "\n" }
            merged[merged.count - 1].text = text
            guard text.isEmpty else { break }
            merged.removeLast()
        }
        while let first = merged.first, isProse(first), first.text.allSatisfy({ $0 == "\n" || $0 == " " }) { merged.removeFirst() }
        return merged
    }

    private func add(_ node: HTMLNode, style: RichRun.Style, link: URL?, to result: inout [RichRun]) {
        switch node {
        case .text(let text):
            result.append(RichRun(style.contains(.code) ? text : Self.collapsed(text), style: style, link: link))
        case .element(let name, _, let children):
            var style = style, link = link
            switch name {
            case "br":
                result.append(RichRun("\n", style: style, link: nil))
                return
            case "img":
                if let image = image(node) { result.append(RichRun(node["alt"] ?? "", style: style, link: link, image: image)) }
                return
            case "picture":
                guard let shown = children.first(where: { $0.name == "img" }), var image = image(shown) else { return }
                image.darkURL = children.first { $0.name == "source" && $0["media"]?.contains("dark") == true }
                    .flatMap { url($0["srcset"]?.split(separator: " ").first.map(String.init)) }
                if let light = children.first(where: { $0.name == "source" && $0["media"]?.contains("light") == true })
                    .flatMap({ url($0["srcset"]?.split(separator: " ").first.map(String.init)) }) { image.url = light }
                result.append(RichRun(shown["alt"] ?? "", style: style, link: link, image: image))
                return
            case "input": return
            case "relative-time", "time-ago", "local-time":
                // The page turns it into "3 days ago"; what's written in it is for machines.
                if let date = node["datetime"].flatMap(Self.date) {
                    result.append(RichRun(date.formatted(date: .abbreviated, time: .shortened), style: style, link: link))
                    return
                }
            case "strong", "b": style.insert(.bold)
            case "em", "i", "cite", "var": style.insert(.italic)
            case "code", "tt", "samp": style.insert(.code)
            case "kbd": style.insert(.key)
            case "del", "s", "strike": style.insert(.strike)
            case "sub", "small": style.insert(.small)
            case "sup": style.insert([.small, .raised])
            case "a":
                if node.has(class: "user-mention") || node.has(class: "team-mention") { style.insert(.mention) }
                // GitHub puts a link to the picture itself around each one.
                link = url(node["href"]) ?? link
                if children.count == 1, children[0].name == "img", children[0]["src"].map({ $0 == node["href"] }) == true { link = nil }
            default: break
            }
            for child in children { add(child, style: style, link: link, to: &result) }
        }
    }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }

    /// Any stretch of white space is one space.
    private static func collapsed(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == 32 || (9 ... 13).contains($0) }) else { return text }
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var wasSpace = false
        for character in text.unicodeScalars {
            let isSpace = character.value == 32 || (9 ... 13).contains(character.value)
            if !isSpace { result.unicodeScalars.append(character) } else if !wasSpace { result.append(" ") }
            wasSpace = isSpace
        }
        return result
    }

    private func image(_ node: HTMLNode) -> RichImage? {
        guard let source = url(node["src"]) else { return nil }
        func size(_ text: String?) -> Double? { text.flatMap { Double($0.trimmingSuffix { $0.isLetter }) }.flatMap { $0 > 0 ? $0 : nil } }
        return RichImage(url: source, width: size(node["width"]), height: size(node["height"]))
    }

    /// A web address, with the server's where it names none. Places in the page ("#…") aren't anywhere here.
    private func url(_ text: String?) -> URL? {
        guard let text, !text.isEmpty, !text.hasPrefix("#"), let url = URL(string: text, relativeTo: server)?.absoluteURL,
              url.scheme == "https" || url.scheme == "http" || url.scheme == "mailto" else { return nil }
        return url
    }
}

private extension StringProtocol {
    func trimmingSuffix(while matches: (Character) -> Bool) -> String {
        var end = endIndex
        while end > startIndex, matches(self[index(before: end)]) { end = index(before: end) }
        return String(self[..<end])
    }
}
