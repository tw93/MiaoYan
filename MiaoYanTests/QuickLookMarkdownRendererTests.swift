import XCTest

final class QuickLookMarkdownRendererTests: XCTestCase {
    func testRendersWarmPaperHTMLWithGFMAndStats() {
        let markdown = """
            ---
            title: Quick Look Sample
            tags: [macOS, Markdown]
            ---

            # 妙言 Quick Look

            支持 ==高亮== 和 *中文强调*。

            - [x] Task done
            - [ ] Task pending

            | Col A | Col B |
            | --- | --- |
            | 1 | 2 |

            ```swift
            // Highlight comment
            let answer = 42
            let text = "hello"
            ```
            """

        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: "Demo")

        XCTAssertTrue(html.contains("#FDFCF9"))
        XCTAssertTrue(html.contains("#1E1D1B"))
        XCTAssertTrue(html.contains("<details class=\"ql-frontmatter\">"))
        XCTAssertTrue(html.contains("tags: [macOS, Markdown]"))
        XCTAssertTrue(html.contains("<mark>高亮</mark>"))
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("type=\"checkbox\""))
        XCTAssertTrue(html.contains("data-lang=\"swift\""))
        XCTAssertTrue(html.contains("<span class=\"hl-k\">let</span>"))
        XCTAssertTrue(html.contains("<span class=\"hl-s\">&quot;hello&quot;</span>"))
        XCTAssertTrue(html.contains("<span class=\"hl-c\">// Highlight comment</span>"))
        XCTAssertTrue(html.contains("<span class=\"hl-n\">42</span>"))
        XCTAssertTrue(html.contains("MiaoYan"))
    }

    func testTransformsGitHubAlertsAndEscapesRawHTMLScripts() {
        let markdown = """
            > [!TIP]
            > Press Space in Finder to preview Markdown.

            <script>alert('xss')</script>
            """

        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: "Alert")

        XCTAssertTrue(html.contains("markdown-alert-tip"))
        XCTAssertTrue(html.contains("markdown-alert-icon"))
        XCTAssertTrue(html.contains("Tip"))
        XCTAssertFalse(html.contains("<script>alert('xss')</script>"))
    }

    func testAlertsFollowThePreviewsRule() {
        func body(_ markdown: String) -> String {
            let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: nil)
            return String(html[html.range(of: "<article")!.lowerBound..<html.range(of: "</article>")!.upperBound])
        }
        XCTAssertTrue(body("> [!note]\n> Lowercase.").contains("markdown-alert-note"))
        XCTAssertTrue(body("> [!WARNING] On the same line.").contains("markdown-alert-warning"))
        XCTAssertTrue(body("> [!TIP]\n>\n> - A list after a blank line.").contains("markdown-alert-tip"))
        XCTAssertFalse(body("> [!NOTE]: glued to text").contains("markdown-alert-note"))

        let nested = body("> [!NOTE]\n> Outer.\n>\n> > Inner quote.\n>\n> After it.")
        let after = nested.range(of: "After it.")!.lowerBound
        XCTAssertGreaterThan(nested.range(of: "</div>")!.lowerBound, after, "the alert ends after its last line, not at the inner quote")
        XCTAssertEqual(nested.components(separatedBy: "<blockquote").count, nested.components(separatedBy: "</blockquote>").count)
    }

    func testEmptyAndLooseTaskItemsDrawTheirBoxes() {
        let empty = QuickLookMarkdownRenderer.renderDocument(markdown: "- [ ]\n- [x]\n- [ ] text", title: nil)
        XCTAssertFalse(empty.contains("<li>["))
        XCTAssertEqual(empty.components(separatedBy: "<input type=\"checkbox\"").count - 1, 3)

        let loose = QuickLookMarkdownRenderer.renderDocument(markdown: "- [ ] one\n\n- [x] two", title: nil)
        XCTAssertNotNil(loose.range(of: #"<li><p><input type="checkbox"[^>]*/>\s*one"#, options: .regularExpression), loose)
    }

    func testAWikilinksBarDoesNotSplitATableCell() {
        let html = QuickLookMarkdownRenderer.renderDocument(
            markdown: "| Note | Who |\n| --- | --- |\n| [[Plan|the plan]] | Ann |\n\n`[[A|B]]`", title: nil)
        XCTAssertTrue(html.contains("<td>the plan</td>\n<td>Ann</td>"), html)
        XCTAssertTrue(html.contains("<code>[[A|B]]</code>"))
    }

    func testReplacesLocalImagesWithQuietPillsAndKeepsRemoteImages() {
        let markdown = """
            ![MiaoYan Shot](assets/shot.png)
            ![remote](https://miaoyan.app/logo.png)
            """

        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: "Images")

        XCTAssertTrue(html.contains("class=\"ql-img-pill\""))
        XCTAssertTrue(html.contains("MiaoYan Shot · assets/shot.png"))
        XCTAssertTrue(html.contains("src=\"https://miaoyan.app/logo.png\""))
    }

    func testWrapsTablesInScrollContainerAndPreservesAlignment() {
        let markdown = """
            | Left | Center | Right |
            | :--- | :---: | ---: |
            | a | b | c |
            """

        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: "Tables")

        XCTAssertTrue(html.contains("<div class=\"table-scroll\"><table"))
        XCTAssertTrue(html.contains("</table></div>"))
        XCTAssertTrue(html.contains(".heti th:not([align]), .heti td:not([align])"))
    }

    func testSingleTildeStaysLiteralWhileDoubleTildeStrikesThrough() {
        let html = QuickLookMarkdownRenderer.renderDocument(
            markdown: "预计 ~900/多~，另 ~5kg~，以及 ~~已删除~~ 与 ~foo~。",
            title: "Strikethrough"
        )
        XCTAssertTrue(html.contains("预计 ~900/多~，另 ~5kg~"), html)
        XCTAssertTrue(html.contains("~foo~"), html)
        XCTAssertTrue(html.contains("<del>已删除</del>"), html)
        XCTAssertFalse(html.contains("<del>900/多</del>"), html)
        XCTAssertFalse(html.contains("<del>foo</del>"), html)
    }

    private func article(_ markdown: String) throws -> String {
        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: "Raw")
        let start = try XCTUnwrap(html.range(of: "<article id=\"write\" class=\"heti\">"))
        let end = try XCTUnwrap(html.range(of: "</article>"))
        return html[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// cmark leaves a comment where a note has HTML, so its pictures, videos
    /// and tables were missing from Finder without a word.
    func testRawHTMLShowsItsPicturesAsPillsAndItsText() throws {
        let html = try article(
            """
            Before <img src="a&amp;b.png" alt='Shot' width=200> after<br>next <kbd>Cmd</kbd>

            <p align="center"><img src=https://miaoyan.app/logo.png onerror="alert(1)"></p>

            <video controls>
              <source src="clip.mov">
              <source src="clip.webm">
            </video>

            <table>
            <tr><td>One</td><td>Two</td></tr>
            <tr><td>Fish &amp; <b>chips</b></td></tr>
            </table>

            | A | B |
            | --- | --- |
            | x<br>y | <img src="cell.png"> |

            <!-- a comment -->
            <div>

            **Inside**

            </div>
            """)
        XCTAssertTrue(html.contains("</svg>Shot · a&amp;b.png</span> after<br />next Cmd</p>"), html)
        XCTAssertTrue(html.contains("</svg>https://miaoyan.app/logo.png</span></p>"), html)
        XCTAssertTrue(html.contains("</svg>clip.mov</span>"), html)
        XCTAssertFalse(html.contains("clip.webm"), html)
        XCTAssertTrue(html.contains("<p>One Two<br />\nFish &amp; chips</p>"), html)
        XCTAssertTrue(html.contains("<td>x<br />y</td>"), html)
        XCTAssertTrue(html.contains("</svg>cell.png</span></td>"), html)
        XCTAssertTrue(html.contains("<strong>Inside</strong>"), html)
        for gone in ["raw HTML omitted", "onerror", "a comment", "<img", "<video", "<div>"] {
            XCTAssertFalse(html.contains(gone), "\(gone) in \(html)")
        }
    }

    func testScriptAndStyleContentsNeverShow() throws {
        let html = try article(
            """
            Start <script>inline()</script> middle <STYLE>a{b:c}</STYLE> end

            <script>
            block()

            stillBlock()
            </script>

            <div><script>

            opened **bold** ![pic](shown.png) `code`

            </script></div>

            <p title="</p><script>x">quoted</p><scr<script>y</script>ipt>z

            A <style> tag that is never closed keeps the rest.
            """)
        for gone in ["inline()", "a{b:c}", "block()", "stillBlock", "opened", "bold", "shown.png", "code", "<script", "<style", "<scr"] {
            XCTAssertFalse(html.contains(gone), "\(gone) in \(html)")
        }
        XCTAssertTrue(html.contains("Start  middle  end"), html)
        XCTAssertTrue(html.contains("tag that is never closed keeps the rest."), html)
    }

    /// HTML inside an image's alt has no comment of its own, so what follows
    /// must not slip by one.
    func testRawHTMLInAnAltDoesNotShiftTheRest() throws {
        let html = try article("![a<br>b](https://miaoyan.app/a.png) then<br>here")
        XCTAssertTrue(html.contains("alt=\"a&lt;br&gt;b\" /> then<br />here"), html)
    }

    /// The preview's rule: a comparison, an address or code is no highlight.
    func testHighlightsFollowThePreviewsRule() throws {
        let html = try article("if a == b and c == d\n\n[x](https://a.b/==c==) `==d==` ==see [y](u?a=1)==")
        XCTAssertTrue(html.contains("if a == b and c == d"), html)
        XCTAssertTrue(html.contains("href=\"https://a.b/==c==\""), html)
        XCTAssertTrue(html.contains("<code>==d==</code>"), html)
        XCTAssertTrue(html.contains("<mark>see <a href=\"u?a=1\">y</a></mark>"), html)
    }

    /// A `&` in an image's name or alt showed as `&amp;`.
    func testAnImagePillShowsItsNameAsWritten() throws {
        let html = try article("![Fish & chips](a&b.png)")
        XCTAssertTrue(html.contains("</svg>Fish &amp; chips · a&amp;b.png</span>"), html)
    }

    /// An escaped `\==` is no highlight, and code keeps the backslash.
    func testAnEscapedHighlightStaysText() throws {
        let html = try article(
            #"""
            \==plain== and ==marked== `\==code==` [l](https://a.b/?q\=1)

            ```
            x \= 1
            ```
            """#)
        XCTAssertTrue(html.contains("==plain== and <mark>marked</mark>"), html)
        XCTAssertTrue(html.contains(#"<code>\==code==</code>"#), html)
        XCTAssertTrue(html.contains("href=\"https://a.b/?q=1\""), html)
        XCTAssertTrue(html.contains(#"x \= 1"#), html)
    }

    /// A file of unclosed tags read itself to the end again from each one.
    func testUnclosedTagsDoNotHoldThePreview() throws {
        for piece in ["<a ", "<a \""] {
            let started = Date()
            _ = try article("<div>" + String(repeating: piece, count: 40_000))
            XCTAssertLessThan(Date().timeIntervalSince(started), 5, piece)
        }
    }

    func testProtectsMathSpansPreservesDetailsAndUsesVideoPillIcon() throws {
        let html = try article(
            """
            Formula $a_1 * b_2 + c_3$ and block:

            $$x_i * y_j$$

            <details open onclick="alert(1)"><summary>Expandable</summary>
            Hidden text
            </details>

            <video src="demo.mp4"></video>
            """)
        XCTAssertTrue(html.contains("<span class=\"ql-math\">$a_1 * b_2 + c_3$</span>"), html)
        XCTAssertTrue(html.contains("<span class=\"ql-math\">$$x_i * y_j$$</span>"), html)
        XCTAssertFalse(html.contains("<em>"), "Math underscores/asterisks must not produce <em>: \(html)")
        XCTAssertTrue(html.contains("<details open>"), html)
        XCTAssertTrue(html.contains("<summary>Expandable</summary>"), html)
        XCTAssertFalse(html.contains("onclick"), html)
        XCTAssertTrue(html.contains("demo.mp4</span>"), html)
    }
}
