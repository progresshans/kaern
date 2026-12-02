import Foundation

/// What a piece of code is, for its color in a diff (Settings › Diff › Highlight syntax).
public enum SyntaxKind: UInt8, Sendable, Hashable, CaseIterable {
    case keyword, string, comment, number, type, function, attribute, preprocessor, tag, property, constant, variable
}

/// A colored stretch of one line: Characters of the line's raw text, counted as `WordMarks` count them.
public struct SyntaxSpan: Sendable, Hashable {
    public var range: Range<Int>
    public var kind: SyntaxKind

    public init(_ range: Range<Int>, _ kind: SyntaxKind) {
        self.range = range
        self.kind = kind
    }
}

/// A language as the highlighter reads it: its words, comments and strings, and the few rules of its own that a
/// line-by-line reading can follow. It colors what a diff shows, a few lines of a file at a time, so it reads lines,
/// not a whole program: a comment or string that goes on carries to the next line of the hunk.
public struct SyntaxLanguage: Sendable, Hashable {
    public struct Quote: Sendable, Hashable {
        var open: String
        var close: String
        var multiline = false
        var escapes = true
    }

    public enum Structure: Sendable, Hashable { case code, markup, markdown }

    public var name: String
    var structure: Structure = .code
    var keywords: Set<String> = []
    var types: Set<String> = []
    var constants: Set<String> = []
    var lineComments: [String] = []
    var blockComments: [[String]] = []
    var quotes: [Quote] = []
    var caseInsensitive = false
    /// A quote right after a letter or digit starts no string (YAML's `Kaern's tests`, a shell's `don't`).
    var quotesAfterWords = true
    /// "#" starts a comment only at the start of a line or after a space ("a#b" in a shell isn't one).
    var hashCommentNeedsSpace = false
    /// "@name": an attribute or decorator (Swift, Java, Python…), or what `atKind` says (Ruby's variables).
    var atNames = false
    var atKind: SyntaxKind = .attribute
    /// A line starting with "#" is a preprocessor directive (C, C++, Objective-C, C#).
    var preprocessorLines = false
    /// "#name" is a compiler directive (Swift's #if, #available).
    var hashDirectives = false
    /// "$name", "${…}" and "$(…)" are variables (shell, PHP, Make).
    var dollarVariables = false
    /// A capitalized name is a type.
    var capitalizedTypes = true
    /// A name followed by "(" is a function.
    var functionCalls = true
    /// Characters a name has besides letters, digits and "_".
    var nameExtras: Set<Character> = []
    /// `key:` (YAML, a Makefile target) or `key =` (TOML, INI) at the start of a line, colored `lineKeyKind`.
    var lineKey: Character?
    var lineKeyKind: SyntaxKind = .property
    /// `[section]` at the start of a line (TOML, INI).
    var sections = false
    /// A string followed by ":" is a key (JSON).
    var stringKeys = false
    /// CSS: a name before ":" on a line without "{" is a property; "#fff" is a number; "@media" a keyword.
    var css = false
    /// Rust: 'a is a lifetime, name! a macro, #[…] an attribute.
    var rust = false

}

/// Colors lines of code (`SyntaxLanguage`).
public enum SyntaxHighlighter {
    /// Lines longer than this aren't colored: minified code, data.
    public static let longestLine = 1_500

    /// What goes on from one line to the next.
    enum State: Equatable {
        case normal
        case comment(close: String)
        case string(close: String, escapes: Bool)
        /// Markup: inside a tag, among its attributes.
        case tag
    }

    /// The language of a file, from its name; `nil` for one Kaern doesn't color.
    public static func language(forPath path: String) -> SyntaxLanguage? {
        let name = (path as NSString).lastPathComponent
        let lower = name.lowercased()
        if let language = Languages.byName[lower] { return language }
        if lower.hasPrefix("dockerfile") || lower.hasSuffix(".dockerfile") { return Languages.dockerfile }
        if lower.hasPrefix("makefile") || lower.hasSuffix(".mk") { return Languages.make }
        let ext = (lower as NSString).pathExtension
        return ext.isEmpty ? nil : Languages.byExtension[ext]
    }

    /// The lines of one side of a hunk, in order; a comment or string that goes on carries to the next line.
    public static func highlight(_ lines: [String], in language: SyntaxLanguage) -> [[SyntaxSpan]] {
        var state = State.normal
        return lines.map { highlight(line: $0, language, &state) }
    }

    /// One line, after the lines before it (`state`: what they left open). A line too long to color starts over.
    static func highlight(line text: String, _ language: SyntaxLanguage, _ state: inout State) -> [SyntaxSpan] {
        // Bytes first: counting them costs nothing, and a line has no more Characters than bytes.
        guard text.utf8.count <= longestLine || text.count <= longestLine else {
            state = .normal
            return []
        }
        var reader = Reader(text: Array(text), language: language)
        switch language.structure {
        case .code: reader.code(&state)
        case .markup: reader.markup(&state)
        case .markdown: reader.markdown(&state)
        }
        return reader.spans
    }
}

/// The lines of one side of a hunk, colored as they're asked for. A diff shows a screenful of a file whose hunk may
/// run to thousands of lines, so the reading stops a little past the line asked for and goes on from there the next
/// time: what a line is depends on the lines before it (a comment or string that goes on), never on those after.
public struct SyntaxLines: Sendable {
    /// How many lines past the one asked for are read with it: the next ones to scroll into view.
    public static let ahead = 100

    private let lines: [String]
    private let language: SyntaxLanguage
    private var state = SyntaxHighlighter.State.normal
    private var spans: [[SyntaxSpan]] = []

    public init(_ lines: [String], in language: SyntaxLanguage) {
        self.lines = lines
        self.language = language
    }

    /// How many lines have been read so far.
    public var readCount: Int { spans.count }

    /// The colored pieces of line `index`, after reading the lines up to it that weren't read yet.
    public mutating func spans(at index: Int) -> [SyntaxSpan] {
        guard lines.indices.contains(index) else { return [] }
        if index >= spans.count {
            let end = min(lines.count, index + 1 + Self.ahead)
            spans.reserveCapacity(end)
            for line in lines[spans.count..<end] {
                spans.append(SyntaxHighlighter.highlight(line: line, language, &state))
            }
        }
        return spans[index]
    }
}

/// One line, read once from the start.
private struct Reader {
    let text: [Character]
    let language: SyntaxLanguage
    var spans: [SyntaxSpan] = []
    var index = 0

    init(text: [Character], language: SyntaxLanguage) {
        self.text = text
        self.language = language
    }

    var count: Int { text.count }

    mutating func add(_ start: Int, _ end: Int, _ kind: SyntaxKind) {
        guard end > start else { return }
        spans.append(SyntaxSpan(start..<min(end, count), kind))
    }

    func at(_ token: String, _ position: Int) -> Bool {
        var offset = position
        for character in token {
            guard offset < count, text[offset] == character else { return false }
            offset += 1
        }
        return true
    }

    func find(_ token: String, from position: Int) -> Int? {
        guard let first = token.first else { return nil }
        var offset = position
        while offset < count {
            if text[offset] == first, at(token, offset) { return offset }
            offset += 1
        }
        return nil
    }

    /// Where a string that `close` ends, ends (past `close`), from `position`; `nil` when not on this line.
    func stringEnd(_ close: String, escapes: Bool, from position: Int) -> Int? {
        var offset = position
        while offset < count {
            if escapes, text[offset] == "\\" {
                offset += 2
                continue
            }
            if at(close, offset) { return offset + close.count }
            offset += 1
        }
        return nil
    }

    func isNameStart(_ character: Character) -> Bool {
        character.isLetter || character == "_" || character == "$" && language.nameExtras.contains("$")
    }

    func isName(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || language.nameExtras.contains(character)
    }

    func nameEnd(from position: Int) -> Int {
        var offset = position
        while offset < count, isName(text[offset]) { offset += 1 }
        return offset
    }

    func nextNonSpace(from position: Int) -> Int? {
        var offset = position
        while offset < count, text[offset] == " " || text[offset] == "\t" { offset += 1 }
        return offset < count ? offset : nil
    }

    var firstNonSpace: Int? { nextNonSpace(from: 0) }

    // MARK: Code

    /// Picks up a comment or string the last line left open.
    mutating func carry(_ state: inout SyntaxHighlighter.State) -> Bool {
        switch state {
        case .comment(let close):
            if let end = find(close, from: 0) {
                add(0, end + close.count, .comment)
                index = end + close.count
                state = .normal
            } else {
                add(0, count, .comment)
                return false
            }
        case .string(let close, let escapes):
            if let end = stringEnd(close, escapes: escapes, from: 0) {
                add(0, end, .string)
                index = end
                state = .normal
            } else {
                add(0, count, .string)
                return false
            }
        case .normal, .tag:
            break
        }
        return true
    }

    mutating func code(_ state: inout SyntaxHighlighter.State) {
        guard carry(&state) else { return }
        let start = firstNonSpace
        if language.preprocessorLines, let start, text[start] == "#", index <= start {
            add(start, count, .preprocessor)
            return
        }
        if let key = language.lineKey, index == 0 { _ = lineKey(key) }
        if language.sections, let start, text[start] == "[", index <= start {
            var end = (find("]", from: start) ?? count - 1) + 1
            if end < count, text[end] == "]" { end += 1 }
            add(start, end, .keyword)
            index = max(index, end)
        }
        while index < count {
            let character = text[index]
            if character == " " || character == "\t" {
                index += 1
                continue
            }
            // A block comment before a line one: Lua's `--[[` starts with its `--`.
            if blockComment(&state) { if case .comment = state { return } else { continue } }
            if lineComment() { return }
            // Rust's 'a (a lifetime) before quotes take it for a char.
            if language.rust, rustSpecial() { continue }
            if quoted(&state) { if case .string = state { return } else { continue } }
            if character.isNumber || character == "." && index + 1 < count && text[index + 1].isNumber {
                number()
                continue
            }
            if character == "@", language.atNames, index + 1 < count, isNameStart(text[index + 1]) {
                let end = nameEnd(from: index + 1)
                add(index, end, language.atKind)
                index = end
                continue
            }
            if character == "#" {
                if language.hashDirectives, index + 1 < count, text[index + 1].isLetter {
                    let end = nameEnd(from: index + 1)
                    add(index, end, .preprocessor)
                    index = end
                    continue
                }
                if language.css, index + 1 < count, text[index + 1].isHexDigit {
                    let end = nameEnd(from: index + 1)
                    add(index, end, .number)
                    index = end
                    continue
                }
            }
            if character == "$", language.dollarVariables {
                variable()
                continue
            }
            if character == "@", language.css, index + 1 < count, text[index + 1].isLetter {
                let end = nameEnd(from: index + 1)
                add(index, end, .keyword)
                index = end
                continue
            }
            if isNameStart(character) || character == "-" && language.css && index + 1 < count && text[index + 1] == "-" {
                word()
                continue
            }
            index += 1
        }
    }

    /// `key:` / `key =` at the line's start (after spaces and YAML's "- ").
    mutating func lineKey(_ separator: Character) -> Bool {
        guard var start = firstNonSpace else { return false }
        if separator == ":", text[start] == "-", start + 1 < count, text[start + 1] == " ", let next = nextNonSpace(from: start + 1) {
            start = next
        }
        guard isNameStart(text[start]) || text[start].isNumber || text[start] == "\"" || text[start] == "'" else { return false }
        var end = start
        if text[start] == "\"" || text[start] == "'" {
            guard let close = stringEnd(String(text[start]), escapes: true, from: start + 1) else { return false }
            end = close
        } else {
            while end < count, isName(text[end]) || text[end] == "." || text[end] == "-" || text[end] == "/" || text[end] == "$" {
                end += 1
            }
        }
        let after = nextNonSpace(from: end)
        guard let after, text[after] == separator else { return false }
        if separator == ":", after + 1 < count, text[after + 1] != " ", text[after + 1] != "\t" { return false }
        add(start, end, language.lineKeyKind)
        index = after + 1
        return true
    }

    mutating func lineComment() -> Bool {
        for token in language.lineComments where at(token, index) {
            if token == "#", language.hashCommentNeedsSpace, index > 0, text[index - 1] != " ", text[index - 1] != "\t" { continue }
            add(index, count, .comment)
            index = count
            return true
        }
        return false
    }

    mutating func blockComment(_ state: inout SyntaxHighlighter.State) -> Bool {
        for pair in language.blockComments where at(pair[0], index) {
            if let end = find(pair[1], from: index + pair[0].count) {
                add(index, end + pair[1].count, .comment)
                index = end + pair[1].count
            } else {
                add(index, count, .comment)
                index = count
                state = .comment(close: pair[1])
            }
            return true
        }
        return false
    }

    /// The quotes are listed longer first, so `"""` wins over `"`.
    mutating func quoted(_ state: inout SyntaxHighlighter.State) -> Bool {
        if !language.quotesAfterWords, index > 0, text[index - 1].isLetter || text[index - 1].isNumber { return false }
        for quote in language.quotes where at(quote.open, index) {
            let start = index
            if let end = stringEnd(quote.close, escapes: quote.escapes, from: index + quote.open.count) {
                var kind = SyntaxKind.string
                if language.stringKeys, let next = nextNonSpace(from: end), text[next] == ":" { kind = .property }
                add(start, end, kind)
                index = end
            } else {
                add(start, count, .string)
                index = count
                if quote.multiline { state = .string(close: quote.close, escapes: quote.escapes) }
            }
            return true
        }
        return false
    }

    mutating func number() {
        let start = index
        if text[index] == "0", index + 1 < count, "xXbBoO".contains(text[index + 1]) {
            index += 2
            while index < count, text[index].isHexDigit || text[index] == "_" { index += 1 }
        } else {
            while index < count {
                let character = text[index]
                if character.isNumber || character == "_" || character == "." && index + 1 < count && text[index + 1].isNumber {
                    index += 1
                } else if (character == "e" || character == "E"), index + 1 < count,
                          text[index + 1].isNumber || (text[index + 1] == "-" || text[index + 1] == "+") && index + 2 < count && text[index + 2].isNumber {
                    index += 2
                } else {
                    break
                }
            }
        }
        // Units and suffixes: 10px, 1.5em, 100%, 10u, 2.0f.
        while index < count, text[index].isLetter || text[index] == "%" { index += 1 }
        add(start, index, .number)
    }

    mutating func variable() {
        let start = index
        index += 1
        if index < count, text[index] == "{" || text[index] == "(" {
            let close: Character = text[index] == "{" ? "}" : ")"
            while index < count, text[index] != close { index += 1 }
            index = min(index + 1, count)
        } else {
            while index < count, isName(text[index]) || "@#?$!*-".contains(text[index]) && index == start + 1 { index += 1 }
        }
        add(start, index, .variable)
    }

    mutating func word() {
        let start = index
        index = nameEnd(from: index)
        let word = String(text[start..<index])
        let key = language.caseInsensitive ? word.lowercased() : word
        let kind: SyntaxKind?
        if language.keywords.contains(key) {
            kind = .keyword
        } else if language.constants.contains(key) {
            kind = .constant
        } else if language.types.contains(key) {
            kind = .type
        } else if language.css, let next = nextNonSpace(from: index), text[next] == ":", !text.contains("{") {
            kind = .property
        } else if language.functionCalls, let next = nextNonSpace(from: index), text[next] == "(" {
            kind = .function
        } else if language.capitalizedTypes, let first = word.first, first.isUppercase, word.contains(where: \.isLowercase) {
            kind = .type
        } else {
            kind = nil
        }
        if let kind { add(start, index, kind) }
    }

    /// Rust: 'a (a lifetime, not a char), name! (a macro), #[attribute].
    mutating func rustSpecial() -> Bool {
        let character = text[index]
        if character == "'", index + 1 < count, isNameStart(text[index + 1]) {
            let end = nameEnd(from: index + 1)
            if end >= count || text[end] != "'" {
                add(index, end, .attribute)
                index = end
                return true
            }
        }
        if character == "#", index + 1 < count, text[index + 1] == "[" || text[index + 1] == "!" && index + 2 < count && text[index + 2] == "[" {
            let end = (find("]", from: index) ?? count - 1) + 1
            add(index, end, .attribute)
            index = end
            return true
        }
        if isNameStart(character) {
            let end = nameEnd(from: index)
            if end < count, text[end] == "!", !language.keywords.contains(String(text[index..<end])) {
                add(index, end + 1, .function)
                index = end + 1
                return true
            }
        }
        return false
    }

    // MARK: Markup

    mutating func markup(_ state: inout SyntaxHighlighter.State) {
        if case .tag = state {
            attributes(&state)
        } else if !carry(&state) {
            return
        }
        while index < count {
            if at("<!--", index) {
                if let end = find("-->", from: index + 4) {
                    add(index, end + 3, .comment)
                    index = end + 3
                } else {
                    add(index, count, .comment)
                    state = .comment(close: "-->")
                    return
                }
                continue
            }
            if at("<![CDATA[", index) {
                let end = find("]]>", from: index).map { $0 + 3 } ?? count
                add(index, end, .string)
                index = end
                continue
            }
            if text[index] == "<", index + 1 < count, isNameStart(text[index + 1]) || "/!?".contains(text[index + 1]) {
                let start = index
                index += 1
                if index < count, "/!?".contains(text[index]) { index += 1 }
                while index < count, isName(text[index]) || ":-.".contains(text[index]) { index += 1 }
                add(start, index, .tag)
                state = .tag
                attributes(&state)
                continue
            }
            if text[index] == "&", let end = find(";", from: index), end - index < 10 {
                add(index, end + 1, .constant)
                index = end + 1
                continue
            }
            index += 1
        }
    }

    /// Inside a tag: names, "=" and values, up to its end (which may be on a later line).
    mutating func attributes(_ state: inout SyntaxHighlighter.State) {
        while index < count {
            let character = text[index]
            if character == ">" || character == "/" && index + 1 < count && text[index + 1] == ">" || character == "?" && index + 1 < count && text[index + 1] == ">" {
                let end = character == ">" ? index + 1 : index + 2
                add(index, end, .tag)
                index = end
                state = .normal
                return
            }
            if character == "\"" || character == "'" {
                let end = stringEnd(String(character), escapes: false, from: index + 1) ?? count
                add(index, end, .string)
                index = end
                continue
            }
            if isNameStart(character) {
                let start = index
                while index < count, isName(text[index]) || ":-.".contains(text[index]) { index += 1 }
                add(start, index, .property)
                continue
            }
            index += 1
        }
    }

    // MARK: Markdown

    mutating func markdown(_ state: inout SyntaxHighlighter.State) {
        guard let start = firstNonSpace else { return }
        // A fenced block: its fences and lines are code.
        if at("```", start) || at("~~~", start) {
            add(start, count, .string)
            if case .string = state { state = .normal } else { state = .string(close: String(text[start..<start + 3]), escapes: false) }
            return
        }
        if case .string = state {
            add(0, count, .string)
            return
        }
        if text[start] == "#" {
            var end = start
            while end < count, text[end] == "#" { end += 1 }
            if end < count, text[end] == " " {
                add(start, count, .keyword)
                return
            }
        }
        if text[start] == ">" {
            add(start, count, .comment)
            return
        }
        index = start
        if "-*+".contains(text[start]), start + 1 < count, text[start + 1] == " " {
            add(start, start + 1, .keyword)
            index = start + 2
        } else if text[start].isNumber, let dot = find(". ", from: start), dot - start <= 3, text[start..<dot].allSatisfy(\.isNumber) {
            add(start, dot + 1, .keyword)
            index = dot + 2
        }
        while index < count {
            if text[index] == "`", let end = find("`", from: index + 1) {
                add(index, end + 1, .string)
                index = end + 1
                continue
            }
            if text[index] == "]", index + 1 < count, text[index + 1] == "(", let end = find(")", from: index + 2) {
                add(index + 2, end, .string)
                index = end + 1
                continue
            }
            index += 1
        }
    }
}

// MARK: - Languages

enum Languages {
    private static func words(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    }

    private static let cQuotes = [SyntaxLanguage.Quote(open: "\"", close: "\""), SyntaxLanguage.Quote(open: "'", close: "'")]

    static let swift = SyntaxLanguage(
        name: "Swift",
        keywords: words("""
            associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private
            precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default
            defer do else fallthrough for guard if in repeat return throw switch where while as is try await async throws
            some any super self Self actor nonisolated isolated consuming borrowing mutating nonmutating override required
            convenience dynamic final lazy optional unowned weak indirect willSet didSet get set package sending macro
            """),
        constants: words("true false nil"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "\"\"\"", close: "\"\"\"", multiline: true), .init(open: "\"", close: "\"")],
        atNames: true, hashDirectives: true)

    static let objectiveC = SyntaxLanguage(
        name: "Objective-C",
        keywords: words("""
            auto break case char const continue default do double else enum extern float for goto if inline int long
            register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while
            id self super nil Nil YES NO in out inout bycopy byref oneway instancetype nonatomic atomic strong weak copy
            assign readonly readwrite nullable nonnull class bool true false NULL
            interface implementation end property synthesize dynamic protocol optional required selector encode
            autoreleasepool try catch finally throw import
            """),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "@\"", close: "\""), .init(open: "\"", close: "\""), .init(open: "'", close: "'")],
        atNames: true, atKind: .keyword, preprocessorLines: true)

    static let c = SyntaxLanguage(
        name: "C",
        keywords: words("""
            auto break case char const continue default do double else enum extern float for goto if inline int long
            register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while
            _Bool _Complex _Atomic _Noreturn _Static_assert alignas alignof bool
            class namespace template typename public private protected virtual override final friend operator new delete
            this throw try catch using constexpr consteval constinit decltype explicit mutable noexcept nullptr
            static_cast dynamic_cast reinterpret_cast const_cast co_await co_return co_yield concept requires export module
            """),
        constants: words("true false NULL nullptr"),
        lineComments: ["//"], blockComments: [["/*", "*/"]], quotes: cQuotes, preprocessorLines: true)

    static let csharp = SyntaxLanguage(
        name: "C#",
        keywords: words("""
            abstract as base bool break byte case catch char checked class const continue decimal default delegate do double
            else enum event explicit extern finally fixed float for foreach goto if implicit in int interface internal is
            lock long namespace new object operator out override params private protected public readonly ref return sbyte
            sealed short sizeof stackalloc static string struct switch this throw try typeof uint ulong unchecked unsafe
            ushort using virtual void volatile while var async await dynamic get set init record yield when where with
            """),
        constants: words("true false null"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "@\"", close: "\"", multiline: true, escapes: false), .init(open: "$\"", close: "\""),
                 .init(open: "\"", close: "\""), .init(open: "'", close: "'")],
        preprocessorLines: true)

    static let java = SyntaxLanguage(
        name: "Java",
        keywords: words("""
            abstract assert boolean break byte case catch char class const continue default do double else enum extends final
            finally float for goto if implements import instanceof int interface long native new package private protected
            public return short static strictfp super switch synchronized this throw throws transient try void volatile while
            var record sealed permits non-sealed yield
            """),
        constants: words("true false null"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "\"\"\"", close: "\"\"\"", multiline: true), .init(open: "\"", close: "\""), .init(open: "'", close: "'")],
        atNames: true)

    static let kotlin = SyntaxLanguage(
        name: "Kotlin",
        keywords: words("""
            as break class continue do else for fun if in interface is object package return super this throw try typealias
            typeof val var when while by catch constructor delegate dynamic field file finally get import init param property
            receiver set setparam where abstract actual annotation companion const crossinline data enum expect external final
            infix inline inner internal lateinit noinline open operator out override private protected public reified sealed
            suspend tailrec vararg value
            """),
        constants: words("true false null"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "\"\"\"", close: "\"\"\"", multiline: true, escapes: false), .init(open: "\"", close: "\""),
                 .init(open: "'", close: "'")],
        atNames: true)

    static let scala = SyntaxLanguage(
        name: "Scala",
        keywords: words("""
            abstract case catch class def do else extends final finally for forSome if implicit import lazy match new object
            override package private protected return sealed super this throw trait try type val var while with yield given
            using enum then export extension
            """),
        constants: words("true false null"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "\"\"\"", close: "\"\"\"", multiline: true, escapes: false), .init(open: "\"", close: "\"")],
        atNames: true)

    static let groovy = SyntaxLanguage(
        name: "Groovy",
        keywords: words("""
            abstract as assert boolean break byte case catch char class const continue def default do double else enum extends
            final finally float for goto if implements import in instanceof int interface long native new package private
            protected public return short static super switch synchronized this throw throws trait transient try void
            volatile while var
            """),
        constants: words("true false null"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "'''", close: "'''", multiline: true), .init(open: "\"\"\"", close: "\"\"\"", multiline: true),
                 .init(open: "\"", close: "\""), .init(open: "'", close: "'")],
        atNames: true)

    static let dart = SyntaxLanguage(
        name: "Dart",
        keywords: words("""
            abstract as assert async await base break case catch class const continue covariant default deferred do dynamic
            else enum export extends extension external factory final finally for Function get hide if implements import in
            interface is late library mixin new on operator part required rethrow return sealed set show static super switch
            sync this throw try typedef var void when while with yield
            """),
        constants: words("true false null"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "'''", close: "'''", multiline: true), .init(open: "\"\"\"", close: "\"\"\"", multiline: true),
                 .init(open: "\"", close: "\""), .init(open: "'", close: "'")],
        atNames: true)

    static let go = SyntaxLanguage(
        name: "Go",
        keywords: words("""
            break case chan const continue default defer else fallthrough for func go goto if import interface map package
            range return select struct switch type var
            """),
        types: words("""
            bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16
            uint32 uint64 uintptr any comparable
            """),
        constants: words("true false nil iota"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "`", close: "`", multiline: true, escapes: false), .init(open: "\"", close: "\""), .init(open: "'", close: "'")],
        capitalizedTypes: false)

    static let rust = SyntaxLanguage(
        name: "Rust",
        keywords: words("""
            as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub
            ref return self Self static struct super trait type unsafe use where while union macro_rules
            """),
        types: words("i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result Box"),
        constants: words("true false None Some Ok Err"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "r#\"", close: "\"#", multiline: true, escapes: false), .init(open: "r\"", close: "\"", multiline: true, escapes: false),
                 .init(open: "b\"", close: "\""), .init(open: "\"", close: "\"", multiline: true), .init(open: "'", close: "'")],
        rust: true)

    static let javascript = SyntaxLanguage(
        name: "JavaScript",
        keywords: words("""
            async await break case catch class const continue debugger default delete do else export extends finally for
            from function get if import in instanceof let new of return set static super switch this throw try typeof var
            void while with yield as satisfies
            """),
        constants: words("true false null undefined NaN Infinity"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "`", close: "`", multiline: true), .init(open: "\"", close: "\""), .init(open: "'", close: "'")],
        atNames: true, nameExtras: ["$"])

    static let typescript: SyntaxLanguage = {
        var language = javascript
        language.name = "TypeScript"
        language.keywords.formUnion(words("""
            abstract declare enum implements interface keyof namespace private protected public readonly type infer is
            asserts override accessor module
            """))
        language.types = words("string number boolean any unknown never void object symbol bigint")
        return language
    }()

    static let python = SyntaxLanguage(
        name: "Python",
        keywords: words("""
            and as assert async await break class continue def del elif else except finally for from global if import in is
            lambda nonlocal not or pass raise return try while with yield match case type print self cls
            """),
        constants: words("True False None"),
        lineComments: ["#"],
        quotes: ["f\"\"\"", "r\"\"\"", "b\"\"\"", "\"\"\"", "f'''", "r'''", "b'''", "'''"].map {
            .init(open: $0, close: String($0.suffix(3)), multiline: true, escapes: !$0.hasPrefix("r"))
        } + ["f\"", "r\"", "b\"", "u\"", "rb\"", "br\"", "fr\"", "rf\"", "\"", "f'", "r'", "b'", "u'", "rb'", "br'", "fr'", "rf'", "'"].map {
            .init(open: $0, close: String($0.suffix(1)), escapes: !$0.contains("r"))
        },
        atNames: true)

    static let ruby = SyntaxLanguage(
        name: "Ruby",
        keywords: words("""
            BEGIN END alias and begin break case class def defined? do else elsif end ensure for if in module next not or redo
            rescue retry return self super then undef unless until when while yield require require_relative include extend
            attr_reader attr_writer attr_accessor private protected public raise lambda proc puts
            """),
        constants: words("true false nil"),
        lineComments: ["#"], blockComments: [["=begin", "=end"]],
        quotes: [.init(open: "\"", close: "\""), .init(open: "'", close: "'"), .init(open: "`", close: "`")],
        atNames: true, atKind: .variable, dollarVariables: true, nameExtras: ["?", "!"])

    static let php = SyntaxLanguage(
        name: "PHP",
        keywords: words("""
            abstract and array as break callable case catch class clone const continue declare default do echo else elseif
            empty enddeclare endfor endforeach endif endswitch endwhile enum extends final finally fn for foreach function
            global goto if implements include include_once instanceof insteadof interface isset list match namespace new or
            print private protected public readonly require require_once return static switch throw trait try unset use var
            while xor yield php
            """),
        constants: words("true false null TRUE FALSE NULL"),
        lineComments: ["//", "#"], blockComments: [["/*", "*/"]], quotes: cQuotes,
        dollarVariables: true)

    static let shell = SyntaxLanguage(
        name: "Shell",
        keywords: words("""
            if then else elif fi case esac for select while until do done in function time coproc return exit export local
            readonly declare typeset unset shift source alias set trap eval exec break continue echo printf cd test
            """),
        constants: words("true false"),
        lineComments: ["#"],
        quotes: [.init(open: "\"", close: "\"", multiline: true), .init(open: "'", close: "'", multiline: true, escapes: false)],
        quotesAfterWords: false, hashCommentNeedsSpace: true, dollarVariables: true, capitalizedTypes: false,
        functionCalls: false, nameExtras: ["-"])

    static let powershell = SyntaxLanguage(
        name: "PowerShell",
        keywords: words("""
            begin break catch class continue data define do dynamicparam else elseif end enum exit filter finally for foreach
            from function if in param process return switch throw trap try until using var while
            """),
        lineComments: ["#"], blockComments: [["<#", "#>"]],
        quotes: [.init(open: "\"", close: "\""), .init(open: "'", close: "'", escapes: false)],
        caseInsensitive: true, quotesAfterWords: false, dollarVariables: true, capitalizedTypes: false, nameExtras: ["-"])

    static let sql = SyntaxLanguage(
        name: "SQL",
        keywords: words("""
            select from where and or not insert into values update set delete create table alter drop index view trigger
            primary key foreign references unique default null is in like between exists join left right inner outer full
            cross on as order by group having limit offset union all distinct case when then else end begin commit rollback
            transaction if returns return function procedure declare with recursive grant revoke database schema column
            constraint check cascade asc desc count sum avg min max cast coalesce
            """),
        types: words("int integer bigint smallint text varchar char boolean bool date time timestamp timestamptz numeric decimal float real double serial uuid json jsonb blob"),
        constants: words("true false"),
        lineComments: ["--"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "'", close: "'", escapes: false), .init(open: "\"", close: "\"", escapes: false)],
        caseInsensitive: true, capitalizedTypes: false)

    static let lua = SyntaxLanguage(
        name: "Lua",
        keywords: words("and break do else elseif end for function goto if in local not or repeat return then until while"),
        constants: words("true false nil"),
        lineComments: ["--"], blockComments: [["--[[", "]]"]],
        quotes: [.init(open: "[[", close: "]]", multiline: true, escapes: false), .init(open: "\"", close: "\""), .init(open: "'", close: "'")])

    static let markup = SyntaxLanguage(name: "Markup", structure: .markup, capitalizedTypes: false, functionCalls: false)

    static let css = SyntaxLanguage(
        name: "CSS",
        constants: words("important inherit initial unset none auto"),
        lineComments: [], blockComments: [["/*", "*/"]], quotes: cQuotes,
        capitalizedTypes: false, functionCalls: true, nameExtras: ["-"], css: true)

    static let scss: SyntaxLanguage = {
        var language = css
        language.name = "SCSS"
        language.lineComments = ["//"]
        language.dollarVariables = true
        return language
    }()

    static let json = SyntaxLanguage(
        name: "JSON",
        constants: words("true false null"),
        lineComments: ["//"], blockComments: [["/*", "*/"]],
        quotes: [.init(open: "\"", close: "\"")],
        capitalizedTypes: false, functionCalls: false, stringKeys: true)

    static let yaml = SyntaxLanguage(
        name: "YAML",
        constants: words("true false null yes no on off True False Null Yes No On Off TRUE FALSE NULL ~"),
        lineComments: ["#"],
        quotes: [.init(open: "\"", close: "\""), .init(open: "'", close: "'", escapes: false)],
        quotesAfterWords: false, hashCommentNeedsSpace: true, capitalizedTypes: false, functionCalls: false,
        nameExtras: ["-"], lineKey: ":")

    static let toml = SyntaxLanguage(
        name: "TOML",
        constants: words("true false"),
        lineComments: ["#"],
        quotes: [.init(open: "\"\"\"", close: "\"\"\"", multiline: true), .init(open: "'''", close: "'''", multiline: true, escapes: false),
                 .init(open: "\"", close: "\""), .init(open: "'", close: "'", escapes: false)],
        quotesAfterWords: false, capitalizedTypes: false, functionCalls: false, nameExtras: ["-"], lineKey: "=", sections: true)

    static let ini = SyntaxLanguage(
        name: "INI",
        constants: words("true false yes no on off"),
        lineComments: ["#", ";"],
        quotes: [.init(open: "\"", close: "\"")],
        quotesAfterWords: false, capitalizedTypes: false, functionCalls: false, nameExtras: ["-", "."], lineKey: "=",
        sections: true)

    static let markdown = SyntaxLanguage(name: "Markdown", structure: .markdown, capitalizedTypes: false, functionCalls: false)

    static let dockerfile = SyntaxLanguage(
        name: "Dockerfile",
        keywords: words("""
            from run cmd label maintainer expose env add copy entrypoint volume user workdir arg onbuild stopsignal healthcheck
            shell as
            """),
        lineComments: ["#"], quotes: cQuotes,
        caseInsensitive: true, quotesAfterWords: false, hashCommentNeedsSpace: true, dollarVariables: true,
        capitalizedTypes: false, functionCalls: false)

    static let make = SyntaxLanguage(
        name: "Make",
        keywords: words("ifeq ifneq ifdef ifndef else endif include define endef export override unexport vpath"),
        lineComments: ["#"], quotes: cQuotes,
        quotesAfterWords: false, dollarVariables: true, capitalizedTypes: false, functionCalls: false, nameExtras: ["-", "."],
        lineKey: ":", lineKeyKind: .function)

    static let byExtension: [String: SyntaxLanguage] = {
        var map: [String: SyntaxLanguage] = [:]
        func add(_ language: SyntaxLanguage, _ extensions: String) {
            for ext in extensions.split(separator: " ") { map[String(ext)] = language }
        }
        add(swift, "swift swiftinterface")
        add(objectiveC, "m mm")
        add(c, "c h cc cpp cxx c++ hpp hh hxx h++ ino metal cu")
        add(csharp, "cs csx")
        add(java, "java")
        add(kotlin, "kt kts")
        add(scala, "scala sc")
        add(groovy, "groovy gradle gvy")
        add(dart, "dart")
        add(go, "go")
        add(rust, "rs")
        add(javascript, "js mjs cjs jsx")
        add(typescript, "ts mts cts tsx")
        add(python, "py pyi pyw")
        add(ruby, "rb rake gemspec podspec ru")
        add(php, "php")
        add(shell, "sh bash zsh fish ksh command bats")
        add(powershell, "ps1 psm1 psd1")
        add(sql, "sql")
        add(lua, "lua")
        add(markup, "html htm xhtml xml svg plist xib storyboard xcscheme xcworkspacedata entitlements vue svelte xaml csproj resx")
        add(css, "css")
        add(scss, "scss less sass")
        add(json, "json jsonc json5 resolved xcstrings har webmanifest")
        add(yaml, "yml yaml")
        add(toml, "toml")
        add(ini, "ini cfg conf properties editorconfig gitconfig gitmodules npmrc env")
        add(markdown, "md markdown mdx")
        return map
    }()

    static let byName: [String: SyntaxLanguage] = [
        "gemfile": ruby, "podfile": ruby, "fastfile": ruby, "appfile": ruby, "rakefile": ruby, "brewfile": ruby, "dangerfile": ruby,
        "vagrantfile": ruby, ".zshrc": shell, ".bashrc": shell, ".bash_profile": shell, ".zprofile": shell, ".profile": shell,
        ".gitconfig": ini, ".gitmodules": ini, ".editorconfig": ini, ".npmrc": ini, ".env": ini, "package.resolved": json,
        "cmakelists.txt": make, "jenkinsfile": groovy, "podfile.lock": yaml,
    ]
}
