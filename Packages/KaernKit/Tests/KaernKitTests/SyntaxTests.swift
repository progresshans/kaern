import Foundation
import Testing
@testable import KaernKit

/// Diff lines colored by their language, a line at a time with what goes on carried along.
@Suite("Syntax highlighting")
struct SyntaxTests {
    /// The colored pieces of each line, as text and kind.
    private func colored(_ lines: [String], _ path: String) throws -> [[String]] {
        let language = try #require(SyntaxHighlighter.language(forPath: path))
        return zip(lines, SyntaxHighlighter.highlight(lines, in: language)).map { line, spans in
            let characters = Array(line)
            return spans.map { "\($0.kind):" + String(characters[$0.range]) }
        }
    }

    @Test func findsTheLanguageByName() {
        #expect(SyntaxHighlighter.language(forPath: "Kaern/App/main.swift")?.name == "Swift")
        #expect(SyntaxHighlighter.language(forPath: ".github/workflows/ci.yml")?.name == "YAML")
        #expect(SyntaxHighlighter.language(forPath: "Package.resolved")?.name == "JSON")
        #expect(SyntaxHighlighter.language(forPath: "ios/Podfile")?.name == "Ruby")
        #expect(SyntaxHighlighter.language(forPath: "Dockerfile")?.name == "Dockerfile")
        #expect(SyntaxHighlighter.language(forPath: "Makefile")?.name == "Make")
        #expect(SyntaxHighlighter.language(forPath: "web/App.tsx")?.name == "TypeScript")
        #expect(SyntaxHighlighter.language(forPath: "notes.txt") == nil)
        #expect(SyntaxHighlighter.language(forPath: "LICENSE") == nil)
    }

    @Test func swift() throws {
        #expect(try colored(["let name = \"Kaern\" // the app", "@MainActor final class Model: View {", "#if DEBUG",
                             "    let text = \"\"\"", "    two \"lines\"", "    \"\"\"; run(0x1F, 2.5e3)"], "a.swift") == [
            ["keyword:let", "string:\"Kaern\"", "comment:// the app"],
            ["attribute:@MainActor", "keyword:final", "keyword:class", "type:Model", "type:View"],
            ["preprocessor:#if"],
            ["keyword:let", "string:\"\"\""],
            ["string:    two \"lines\""],
            ["string:    \"\"\"", "function:run", "number:0x1F", "number:2.5e3"],
        ])
    }

    @Test func python() throws {
        #expect(try colored(["@app.route(\"/\")", "def run(path):  # go", "    \"\"\"Docs", "    more\"\"\"",
                             "    return f\"{path}\" if path else None"], "tool.py") == [
            ["attribute:@app", "function:route", "string:\"/\""],
            ["keyword:def", "function:run", "comment:# go"],
            ["string:\"\"\"Docs"],
            ["string:    more\"\"\""],
            ["keyword:return", "string:f\"{path}\"", "keyword:if", "keyword:else", "constant:None"],
        ])
    }

    @Test func javascriptAndCComments() throws {
        #expect(try colored(["const total = `a", "b ${x}` /* note", "end */ + 1;"], "app.js") == [
            ["keyword:const", "string:`a"],
            ["string:b ${x}`", "comment:/* note"],
            ["comment:end */", "number:1"],
        ])
        #expect(try colored(["#include <stdio.h>", "int main(void) { return 0; }"], "main.c") == [
            ["preprocessor:#include <stdio.h>"],
            ["keyword:int", "function:main", "keyword:void", "keyword:return", "number:0"],
        ])
    }

    @Test func yamlKeysAndApostrophes() throws {
        #expect(try colored(["name: Kaern's tests  # the suite", "  - run: echo \"hi\"", "on: [push]", "url: http://a#b"], "ci.yml") == [
            ["property:name", "comment:# the suite"],
            ["property:run", "string:\"hi\""],
            ["property:on"],
            ["property:url"],
        ])
    }

    @Test func shellJSONAndMarkup() throws {
        #expect(try colored(["echo \"$HOME\" a#b # done", "if [ -n \"$1\" ]; then exit 1; fi"], "build.sh") == [
            ["keyword:echo", "string:\"$HOME\"", "comment:# done"],
            ["keyword:if", "string:\"$1\"", "keyword:then", "keyword:exit", "number:1", "keyword:fi"],
        ])
        #expect(try colored(["  \"name\": \"kaern\", \"count\": 2, \"ok\": true"], "package.json") == [
            ["property:\"name\"", "string:\"kaern\"", "property:\"count\"", "number:2", "property:\"ok\"", "constant:true"],
        ])
        #expect(try colored(["<div class=\"a\"", "  hidden>hi &amp; bye</div> <!-- x"], "index.html") == [
            ["tag:<div", "property:class", "string:\"a\""],
            ["property:hidden", "tag:>", "constant:&amp;", "tag:</div", "tag:>", "comment:<!-- x"],
        ])
    }

    @Test func markdownRustLuaAndSQL() throws {
        #expect(try colored(["# Title", "- Use `git` and [docs](https://x.io)", "```swift", "let a = 1", "```"], "README.md") == [
            ["keyword:# Title"],
            ["keyword:-", "string:`git`", "string:https://x.io"],
            ["string:```swift"],
            ["string:let a = 1"],
            ["string:```"],
        ])
        #expect(try colored(["fn view<'a>(x: &'a str) { println!(\"{}\", 'c'); }"], "main.rs") == [
            ["keyword:fn", "attribute:'a", "attribute:'a", "type:str", "function:println!", "string:\"{}\"", "string:'c'"],
        ])
        #expect(try colored(["--[[ a block", "comment ]] local x = nil"], "init.lua") == [
            ["comment:--[[ a block"],
            ["comment:comment ]]", "keyword:local", "constant:nil"],
        ])
        #expect(try colored(["SELECT name FROM users WHERE id = 1; -- one"], "q.sql") == [
            ["keyword:SELECT", "keyword:FROM", "keyword:WHERE", "number:1", "comment:-- one"],
        ])
    }

    @Test func leavesLongLinesAloneAndStartsOverAfterThem() throws {
        let long = "\"" + String(repeating: "x", count: SyntaxHighlighter.longestLine) + "\""
        #expect(try colored(["/* open", long, "let x = 1"], "a.swift") == [
            ["comment:/* open"],
            [],
            ["keyword:let", "number:1"],
        ])
    }
}
