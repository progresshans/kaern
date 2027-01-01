import Foundation
import Testing
@testable import KaernKit

/// The HTML in here has the shapes GitHub's answers have (classes included), with made-up words.
@Suite("Texts from GitHub", .hangGuard)
struct RichTextTests {
    private static func blocks(_ html: String) -> [RichBlock] { RichText(html: html).blocks }

    @Test func readsAParagraphsStyles() {
        let html = """
        <p dir="auto">Recovery cleared <strong>confirmed</strong>   shortfall
        markers &amp; <em>made them <code class="notranslate">flicker</code></em>. <del>Not</del> H<sub>2</sub>O, press <kbd>⌘K</kbd></p>
        """
        #expect(Self.blocks(html) == [.paragraph([
            RichRun("Recovery cleared "), RichRun("confirmed", style: .bold), RichRun(" shortfall markers & "), RichRun("made them ", style: .italic),
            RichRun("flicker", style: [.italic, .code]), RichRun(". "), RichRun("Not", style: .strike), RichRun(" H"), RichRun("2", style: .small),
            RichRun("O, press "), RichRun("⌘K", style: .key),
        ])])
    }

    @Test func keepsLineBreaksAndNoStraySpaces() {
        #expect(Self.blocks("<p dir=\"auto\"> First  <br>\nsecond<br>\n<br>\nthird </p>") == [.paragraph([RichRun("First\nsecond\n\nthird")])])
        #expect(Self.blocks("<p dir=\"auto\"> <br> </p>\n\n<p></p>").isEmpty)
        #expect(Self.blocks("") == [])
        #expect(Self.blocks("just text") == [.paragraph([RichRun("just text")])])
    }

    @Test func keepsTheSpacesOfCode() {
        let html = "<p>Run  <code>printf 'a  b'</code> <code> x </code>  to see</p>"
        #expect(Self.blocks(html) == [.paragraph([
            RichRun("Run "), RichRun("printf 'a  b'", style: .code), RichRun(" "), RichRun(" x ", style: .code), RichRun(" to see"),
        ])])
        #expect(Self.blocks("<p> <code>  two</code><br> <code>end  </code> </p>") == [.paragraph([RichRun("  two", style: .code), RichRun("\n"), RichRun("end  ", style: .code)])])
    }

    @Test func readsLinksAndMentions() throws {
        let html = """
        <p dir="auto"><span class="issue-keyword tooltipped tooltipped-se" aria-label="This pull request closes issue #12.">Fixes</span> <a class="issue-link js-issue-link"
          data-id="1" href="https://github.com/progresshans/powerlens/issues/12">#12</a>, as <a class="user-mention notranslate" data-hovercard-type="user"
          href="https://github.com/minji-park">@minji-park</a> saw in <a class="commit-link" href="https://github.com/progresshans/powerlens/commit/5c1f0a8"><tt>5c1f0a8</tt></a>.
          <a href="/progresshans/powerlens/wiki">Wiki</a> <a href="#user-content-top">top</a> <a href="javascript:alert(1)">bad</a></p>
        """
        guard case .paragraph(let runs)? = Self.blocks(html).first else { Issue.record("no paragraph"); return }
        func run(_ text: String) -> RichRun? { runs.first { $0.text == text } }
        #expect(run("#12")?.link?.absoluteString == "https://github.com/progresshans/powerlens/issues/12")
        #expect(run("@minji-park")?.style == .mention)
        #expect(run("5c1f0a8")?.style == .code)
        #expect(run("Wiki")?.link?.absoluteString == "https://github.com/progresshans/powerlens/wiki")
        // Places in GitHub's page and anything that isn't a web address lead nowhere.
        #expect(runs.last == RichRun(" top bad"))
        #expect(runs.plainText.hasPrefix("Fixes #12, as @minji-park saw in 5c1f0a8."))
        let enterprise = RichText(html: "<p><a href=\"/tools/kit\">kit</a></p>", server: URL(string: "https://code.example.com")!)
        #expect(enterprise.blocks == [.paragraph([RichRun("kit", link: URL(string: "https://code.example.com/tools/kit"))])])
    }

    @Test func readsHeadingsRulesAndQuotes() {
        let html = "<h2 dir=\"auto\">What changed</h2><hr>\n<blockquote>\n<p dir=\"auto\">nit: a constant?</p>\n<blockquote><p>older</p></blockquote></blockquote>"
        #expect(Self.blocks(html) == [
            .heading(2, [RichRun("What changed")]), .rule,
            .quote([.paragraph([RichRun("nit: a constant?")]), .quote([.paragraph([RichRun("older")])])]),
        ])
    }

    @Test func readsListsAndTasks() {
        let html = """
        <ul dir="auto"><li>one <strong>bold</strong><ul dir="auto"><li>inside</li></ul></li><li><p dir="auto">two</p><p dir="auto">more</p></li></ul>
        <ol start="3" dir="auto"><li>three</li></ol>
        <ul class="contains-task-list">
        <li class="task-list-item"><input type="checkbox" id="" disabled="" class="task-list-item-checkbox" aria-label="Completed task" checked=""> Unit tests</li>
        <li class="task-list-item"><input type="checkbox" id="" disabled="" class="task-list-item-checkbox" aria-label="Incomplete task"> A hub</li>
        <li class="task-list-item"><p><input type="checkbox" class="task-list-item-checkbox"> Loose</p></li>
        </ul>
        """
        #expect(Self.blocks(html) == [
            .list(RichList(items: [
                .init(blocks: [.paragraph([RichRun("one "), RichRun("bold", style: .bold)]), .list(RichList(items: [.init(blocks: [.paragraph([RichRun("inside")])])]))]),
                .init(blocks: [.paragraph([RichRun("two")]), .paragraph([RichRun("more")])]),
            ])),
            .list(RichList(start: 3, items: [.init(blocks: [.paragraph([RichRun("three")])])])),
            .list(RichList(items: [
                .init(isDone: true, blocks: [.paragraph([RichRun("Unit tests")])]), .init(isDone: false, blocks: [.paragraph([RichRun("A hub")])]),
                .init(isDone: false, blocks: [.paragraph([RichRun("Loose")])]),
            ])),
        ])
    }

    @Test func readsCodeWithItsLanguage() {
        let colored = """
        <div class="highlight highlight-source-swift notranslate position-relative overflow-auto" dir="auto" data-snippet-clipboard-copy-content="let a = 1"><pre class="notranslate"><span class="pl-k">let</span> a <span class="pl-c1">=</span> <span class="pl-c1">1</span>
          <span class="pl-c">// &lt;two&gt;  spaces</span></pre></div>
        """
        #expect(Self.blocks(colored) == [.code("let a = 1\n  // <two>  spaces", language: "swift")])
        let plain = "<div class=\"snippet-clipboard-content notranslate\"><pre class=\"notranslate\"><code class=\"notranslate\">error: 1 &gt; 0\n</code></pre></div>"
        #expect(Self.blocks(plain) == [.code("error: 1 > 0", language: nil)])
        #expect(Self.blocks("<div class=\"highlight highlight-text-shell-session\"><pre>$ ls</pre></div>") == [.code("$ ls", language: "shell-session")])
    }

    @Test func readsTables() {
        let html = """
        <markdown-accessiblity-table data-catalyst=""><table role="table" tabindex="0"><thead><tr><th>Width</th><th align="center">Before</th><th align="right">After</th></tr></thead>
        <tbody><tr><td><strong>620</strong></td><td align="center">cut <code>off</code></td><td align="right">fits</td></tr><tr><td>720</td><td></td></tr></tbody></table></markdown-accessiblity-table>
        <table><tbody><tr><td><ul><li>a</li><li>b</li></ul></td></tr></tbody></table>
        """
        #expect(Self.blocks(html) == [
            .table(RichTable(head: [[RichRun("Width")], [RichRun("Before")], [RichRun("After")]],
                             rows: [[[RichRun("620", style: .bold)], [RichRun("cut "), RichRun("off", style: .code)], [RichRun("fits")]], [[RichRun("720")], [], []]],
                             alignments: [.leading, .center, .trailing])),
            .table(RichTable(head: [], rows: [[[RichRun("• "), RichRun("a"), RichRun("\n• "), RichRun("b")]]], alignments: [.leading])),
        ])
    }

    @Test func readsFoldedPartsAndAlerts() {
        let html = """
        <details><summary>Logs <em>(long)</em></summary>
        <p dir="auto">all green</p></details><details open=""><p>no summary</p></details>
        <div class="markdown-alert markdown-alert-important" dir="auto"><p class="markdown-alert-title" dir="auto"><svg class="octicon" viewBox="0 0 16 16"><path d="M0 1.75"></path></svg>Important</p><p dir="auto">Rebase first.</p></div>
        """
        #expect(Self.blocks(html) == [
            .details(summary: [RichRun("Logs "), RichRun("(long)", style: .italic)], isOpen: false, [.paragraph([RichRun("all green")])]),
            .details(summary: [RichRun("Details")], isOpen: true, [.paragraph([RichRun("no summary")])]),
            .alert(.important, [.paragraph([RichRun("Rebase first.")])]),
        ])
    }

    @Test func readsPictures() throws {
        let html = """
        <p dir="auto"><a target="_blank" rel="noopener noreferrer" href="https://camo.githubusercontent.com/a"><img src="https://camo.githubusercontent.com/a" alt="P1 Badge" data-canonical-src="https://img.example.com/P1" style="max-width: 100%;"></a> Keep it
        <a href="https://example.com"><img width="600" height="12.5px" alt="" src="/shot.png"></a>
        <themed-picture data-catalyst-inline="true"><picture><source media="(prefers-color-scheme: dark)" srcset="https://camo.githubusercontent.com/dark"><source media="(prefers-color-scheme: light)" srcset="https://camo.githubusercontent.com/light 2x"><img alt="Severity" src="https://camo.githubusercontent.com/old"></picture></themed-picture></p>
        <video src="https://private-user-images.githubusercontent.com/v.mp4?jwt=a" controls="controls"></video>
        """
        let read = Self.blocks(html)
        guard case .paragraph(let runs)? = read.first else { Issue.record("no paragraph"); return }
        // The link GitHub puts around a picture leads to the picture: none.
        #expect(runs[0] == RichRun("P1 Badge", image: RichImage(url: URL(string: "https://camo.githubusercontent.com/a")!)))
        #expect(runs[1] == RichRun(" Keep it "))
        #expect(runs[2] == RichRun("", link: URL(string: "https://example.com"), image: RichImage(url: URL(string: "https://github.com/shot.png")!, width: 600, height: 12.5)))
        #expect(runs.last == RichRun("Severity", image: RichImage(url: URL(string: "https://camo.githubusercontent.com/light")!, darkURL: URL(string: "https://camo.githubusercontent.com/dark")!)))
        #expect(read.last == .paragraph([RichRun("Open the video", link: URL(string: "https://private-user-images.githubusercontent.com/v.mp4?jwt=a"))]))
    }

    @Test func readsSuggestionsAndLinesOfAFile() {
        let suggestion = """
        <p dir="auto">nit:</p>
          <div class="my-2 border rounded-2 js-suggested-changes-blob diff-view js-check-hidden-unicode" id=""><div class="f6 p-2 lh-condensed border-bottom d-flex"><div class="flex-auto">
                Suggested change
          </div></div><div itemprop="text" class="blob-wrapper data file rounded-0"><table class="d-table tab-size mb-0 width-full" data-paste-markdown-skip=""><tbody>
            <tr class="border-0"><td class="blob-num blob-num-deletion text-right" data-line-number="8"></td><td class="blob-code-inner blob-code-deletion js-blob-code-deletion blob-code-marker-deletion">    <span class="pl-k">var</span><span class="x"> </span>isConfirmed</td></tr>
            <tr class="border-0"><td class="blob-num blob-num-addition text-right" data-line-number="8"></td><td class="blob-code-inner blob-code-addition js-blob-code-addition blob-code-marker-addition">    <span class="pl-k">let</span> isConfirmed</td></tr>
          </tbody></table></div><div class="js-apply-changes"></div></div>
        """
        #expect(Self.blocks(suggestion) == [.paragraph([RichRun("nit:")]), .suggestion(removed: ["    var isConfirmed"], added: ["    let isConfirmed"])])
        let excerpt = """
        <div class="Box Box--condensed my-2"><div class="Box-header f6"><p class="mb-0 text-bold"><a href="https://github.com/progresshans/powerlens/blob/24f0f39/Main.swift#L8-L9">powerlens/Main.swift</a></p>
        <p class="mb-0 color-fg-muted">Lines 8 to 9 in <a class="commit-tease-sha" href="/progresshans/powerlens/commit/24f0f39">24f0f39</a></p></div>
        <div itemprop="text" class="Box-body p-0 blob-wrapper blob-wrapper-embedded data"><table class="highlight tab-size mb-0 js-file-line-container"><tbody>
        <tr class="border-0"><td id="L8" class="blob-num border-0" data-line-number="8"></td><td id="LC8" class="blob-code border-0 blob-code-inner js-file-line"> <span class="pl-k">import</span> AppKit </td></tr>
        <tr class="border-0"><td id="L9" class="blob-num border-0" data-line-number="9"></td><td id="LC9" class="blob-code border-0 blob-code-inner js-file-line">
        </td></tr></tbody></table></div></div>
        """
        #expect(Self.blocks(excerpt) == [
            .excerpt(title: [RichRun("powerlens/Main.swift", link: URL(string: "https://github.com/progresshans/powerlens/blob/24f0f39/Main.swift#L8-L9"))],
                     firstLine: 8, lines: [" import AppKit", ""]),
        ])
    }

    @Test func readsTimes() {
        let time = Date(timeIntervalSince1970: 1_798_182_072)
        let html = "<p>Completed <relative-time datetime=\"2026-12-25T07:01:12.090911Z\">2026-12-25T07:01:12.090911Z</relative-time> <relative-time datetime=\"?\">then</relative-time></p>"
        #expect(Self.blocks(html) == [.paragraph([RichRun("Completed \(time.formatted(date: .abbreviated, time: .shortened)) then")])])
    }

    @Test func readsFootnotesAndEmoji() {
        let html = """
        <p dir="auto"><g-emoji class="g-emoji" alias="tada">🎉</g-emoji> Done<sup><a href="#user-content-fn-1" id="user-content-fnref-1" data-footnote-ref="" aria-describedby="footnote-label">1</a></sup></p>
        <section data-footnotes="" class="footnotes"><h2 id="footnote-label" class="sr-only" dir="auto">Footnotes</h2><ol dir="auto"><li id="user-content-fn-1"><p dir="auto">Mostly.</p></li></ol></section>
        """
        #expect(Self.blocks(html) == [
            .paragraph([RichRun("🎉 Done"), RichRun("1", style: [.small, .raised])]), .rule, .list(RichList(start: 1, items: [.init(blocks: [.paragraph([RichRun("Mostly.")])])])),
        ])
    }

    /// Whatever comes, the words in it are shown and nothing breaks.
    @Test func readsWhatIsntWellFormed() {
        #expect(Self.blocks("<p>a < b && c > d &unknown; &#x1F600; &#0;</p>") == [.paragraph([RichRun("a < b && c > d &unknown; 😀 \u{0}")])])
        #expect(Self.blocks("<p>one<b>two</p><p>three</i></p>") == [.paragraph([RichRun("one"), RichRun("two", style: .bold)]), .paragraph([RichRun("three")])])
        #expect(Self.blocks("<!-- hidden <p>x</p> --><p>shown</p><!-- never closed <p>y</p>") == [.paragraph([RichRun("shown")])])
        #expect(Self.blocks("<script>alert(1)</script><p title='a>b' data-x=1 hidden>ok</p><img>") == [.paragraph([RichRun("ok")])])
        #expect(Self.blocks("<p>unfinished <a href=\"https://exa") == [.paragraph([RichRun("unfinished")])])
        // As deep as it likes: the words are still there.
        let deep = String(repeating: "<div><blockquote>", count: 5_000) + "bottom" + String(repeating: "</blockquote></div>", count: 5_000)
        func words(_ blocks: [RichBlock]) -> String {
            blocks.map { block in
                switch block {
                case .paragraph(let runs): runs.plainText
                case .quote(let inside): words(inside)
                default: ""
                }
            }.joined()
        }
        #expect(words(Self.blocks(deep)) == "bottom")
    }
}
