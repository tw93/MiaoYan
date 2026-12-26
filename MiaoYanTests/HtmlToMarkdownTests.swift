import XCTest

@testable import MiaoYan

final class HtmlToMarkdownTests: XCTestCase {

    // MARK: - Structure gate

    func testSpanSoupWithoutStructureReturnsNil() {
        let html = "<div><span style=\"color: red\">let</span> <span>x = 1</span></div>"
        XCTAssertNil(HtmlToMarkdown.convertIfStructured(html))
    }

    func testHeadingTriggersConversion() {
        XCTAssertNotNil(HtmlToMarkdown.convertIfStructured("<h2>Title</h2><p>Body</p>"))
    }

    func testUlWordInTextDoesNotTriggerConversion() {
        XCTAssertNil(HtmlToMarkdown.convertIfStructured("<p>an ultimate ulterior plan</p>"))
    }

    // MARK: - Blocks

    func testHeadingsAndParagraphs() {
        let markdown = HtmlToMarkdown.convert("<h1>One</h1><p>First</p><h3>Three</h3><p>Second</p>")
        XCTAssertEqual(markdown, "# One\n\nFirst\n\n### Three\n\nSecond")
    }

    func testUnorderedList() {
        let markdown = HtmlToMarkdown.convert("<ul><li>alpha</li><li>beta</li></ul>")
        XCTAssertEqual(markdown, "- alpha\n- beta")
    }

    func testOrderedListWithNestedList() {
        let markdown = HtmlToMarkdown.convert("<ol><li>first<ul><li>sub</li></ul></li><li>second</li></ol>")
        XCTAssertEqual(markdown, "1. first\n   - sub\n2. second")
    }

    func testBlockquote() {
        let markdown = HtmlToMarkdown.convert("<blockquote><p>quoted words</p></blockquote>")
        XCTAssertEqual(markdown, "> quoted words")
    }

    func testPreCodeWithLanguageClass() {
        let html = "<pre><code class=\"language-swift\">let a = 1\nlet b = 2</code></pre>"
        let markdown = HtmlToMarkdown.convert(html)
        XCTAssertEqual(markdown, "```swift\nlet a = 1\nlet b = 2\n```")
    }

    func testTableWithHeader() {
        let html = "<table><thead><tr><th>Name</th><th>Age</th></tr></thead><tbody><tr><td>Ann</td><td>3</td></tr></tbody></table>"
        let markdown = HtmlToMarkdown.convert(html)
        XCTAssertEqual(markdown, "| Name | Age |\n| --- | --- |\n| Ann | 3 |")
    }

    func testPipeInTableCellEscaped() {
        let html = "<table><tr><th>Expr</th></tr><tr><td>a | b</td></tr></table>"
        let markdown = HtmlToMarkdown.convert(html)
        XCTAssertTrue(markdown.contains("a \\| b"))
    }

    func testHorizontalRule() {
        let markdown = HtmlToMarkdown.convert("<p>above</p><hr><p>below</p>")
        XCTAssertEqual(markdown, "above\n\n---\n\nbelow")
    }

    // MARK: - Inline

    func testInlineFormatting() {
        let markdown = HtmlToMarkdown.convert("<p>mix <strong>bold</strong> and <em>italic</em> and <code>code</code> and <del>gone</del></p>")
        XCTAssertEqual(markdown, "mix **bold** and *italic* and `code` and ~~gone~~")
    }

    func testLink() {
        let markdown = HtmlToMarkdown.convert("<p>see <a href=\"https://example.com\">docs</a> here</p>")
        XCTAssertEqual(markdown, "see [docs](https://example.com) here")
    }

    func testAnchorLinkKeepsTextOnly() {
        let markdown = HtmlToMarkdown.convert("<p>jump <a href=\"#section\">below</a></p>")
        XCTAssertEqual(markdown, "jump below")
    }

    /// GitHub follows each README heading with a permalink that is only an
    /// icon, and Chrome copies its href made absolute: it pasted as a bare
    /// URL line under the heading (maintainer, 2026-11-30).
    func testALinkWithNoWordsPastesNothing() {
        let github =
            "<div class=\"markdown-heading\"><h2 class=\"heading-element\">Install</h2>"
            + "<a class=\"anchor\" aria-label=\"Permalink: Install\" href=\"https://github.com/o/r#install\">"
            + "<svg class=\"octicon octicon-link\" width=\"16\" height=\"16\"><path d=\"m7 3\"></path></svg></a></div>"
        XCTAssertEqual(HtmlToMarkdown.convert(github), "## Install")
        XCTAssertEqual(
            HtmlToMarkdown.convert("<p><a href=\"https://example.com\"><img src=\"https://example.com/a.png\" alt=\"pic\"></a></p>"),
            "[![pic](https://example.com/a.png)](https://example.com)", "a linked image still carries its link")
    }

    func testImage() {
        let markdown = HtmlToMarkdown.convert("<p><img src=\"https://example.com/a.png\" alt=\"pic\"></p>")
        XCTAssertEqual(markdown, "![pic](https://example.com/a.png)")
    }

    func testDataURIImageDropped() {
        let markdown = HtmlToMarkdown.convert("<p>before <img src=\"data:image/png;base64,AAAA\"> after</p>")
        XCTAssertEqual(markdown, "before after")
    }

    func testScriptAndStyleDropped() {
        let html = "<style>p { color: red }</style><script>alert(1)</script><p>kept</p><h1>k</h1>"
        let markdown = HtmlToMarkdown.convert(html)
        XCTAssertFalse(markdown.contains("alert"))
        XCTAssertFalse(markdown.contains("color"))
        XCTAssertTrue(markdown.contains("kept"))
    }

    func testWhitespaceCollapsedInParagraphs() {
        let markdown = HtmlToMarkdown.convert("<p>a\n   lot    of\n whitespace</p>")
        XCTAssertEqual(markdown, "a lot of whitespace")
    }

    func testEntitiesDecoded() {
        let markdown = HtmlToMarkdown.convert("<p>a &amp; b &lt; c</p>")
        XCTAssertEqual(markdown, "a & b < c")
    }

    func testFullDocumentWithHeadIgnored() {
        let html = "<html><head><title>t</title></head><body><h2>Hello</h2><p>World</p></body></html>"
        XCTAssertEqual(HtmlToMarkdown.convert(html), "## Hello\n\nWorld")
    }

    // MARK: - CJK regressions (tidy defaults to Latin-1 without a charset hint)

    func testChineseWithChromeMetaCharsetShorthand() {
        // Chrome writes <meta charset='utf-8'> which tidy ignores; CJK became mojibake.
        let html = "<meta charset='utf-8'><ul><li>第一项</li><li>第二项 <b>加粗</b></li></ul>"
        XCTAssertEqual(HtmlToMarkdown.convert(html), "- 第一项\n- 第二项 **加粗**")
    }

    func testChineseBareFragmentWithoutCharset() {
        // Bare fragments (Safari-style) dropped CJK characters entirely.
        let html = "<h1>中文标题</h1><p>正文内容</p>"
        XCTAssertEqual(HtmlToMarkdown.convert(html), "# 中文标题\n\n正文内容")
    }

    // MARK: - Structure regressions

    func testBlankLinesInsideCodeBlockPreserved() {
        let html = "<pre><code>def a():\n    pass\n\n\ndef b():\n    pass</code></pre>"
        let markdown = HtmlToMarkdown.convert(html)
        XCTAssertTrue(markdown.contains("pass\n\n\ndef b()"), "blank lines inside a fence must survive: \(markdown)")
    }

    func testTextAfterCodeBlockInListItemKeepsOrder() {
        let html = "<ul><li>before<pre><code>code</code></pre>after</li></ul>"
        XCTAssertEqual(HtmlToMarkdown.convert(html), "- before\n  ```\n  code\n  ```\n  after")
    }

    func testTableCellWithNestedListSpaceSeparated() {
        let html = "<table><tr><th>Opts</th></tr><tr><td><ul><li>alpha</li><li>beta</li></ul></td></tr></table>"
        XCTAssertTrue(HtmlToMarkdown.convert(html).contains("| alpha beta |"))
    }

    func testInlineCodeWithEdgeBacktickPadded() {
        let markdown = HtmlToMarkdown.convert("<p>tick <code>`x</code> here</p>")
        XCTAssertEqual(markdown, "tick `` `x `` here")
    }

    func testHeadingWithBrStaysOneLine() {
        XCTAssertEqual(HtmlToMarkdown.convert("<h1>part1<br>part2</h1>"), "# part1 part2")
    }

    // MARK: - Rich clipboard parity (Google Docs, Word, KaTeX, Feishu/Monaco, checkboxes)

    func testClipboardCommentsAndFigureCaptionsSurviveCleanly() {
        let html = "<!--StartFragment--><figure><img src=\"https://example.com/my pic (1).png\" alt=\"shot\"><figcaption>Caption text</figcaption></figure><!--EndFragment-->"
        XCTAssertEqual(
            HtmlToMarkdown.convertIfStructured(html),
            "![shot](https://example.com/my%20pic%20%281%29.png)\n\nCaption text"
        )
    }

    func testGoogleDocsWrapperUnwrapsAndSpanStylesConvert() {
        let html = """
            <b id="docs-internal-guid-123" style="font-weight:normal;">
              <h2>Heading</h2>
              <p><span style="font-weight:700;">Bold</span> and <span style="font-style:italic;">Italic</span> and <span style="text-decoration:line-through;">Gone</span></p>
            </b>
            """
        XCTAssertEqual(HtmlToMarkdown.convertIfStructured(html), "## Heading\n\n**Bold** and *Italic* and ~~Gone~~")
    }

    func testWordMsoListParagraphsBecomeNestedLists() {
        let html = """
            <p class="MsoListParagraph" style="mso-list:l0 level1 lfo1"><span style="mso-list:Ignore">· </span>Top item</p>
            <p class="MsoListParagraph" style="mso-list:l0 level2 lfo1"><span style="mso-list:Ignore">1. </span>Nested step</p>
            """
        XCTAssertEqual(HtmlToMarkdown.convertIfStructured(html), "- Top item\n  1. Nested step")
    }

    func testKaTeXMathExtractsTexAnnotationWithoutDuplicatingHTML() {
        let inlineMath =
            "<span class=\"katex\"><span class=\"katex-mathml\"><math><semantics>"
            + "<mrow><msup><mi>x</mi><mn>2</mn></msup></mrow>"
            + "<annotation encoding=\"application/x-tex\">x^2 + y_1</annotation>"
            + "</semantics></math></span><span class=\"katex-html\">x2+y1</span></span>"
        let displayMath =
            "<span class=\"katex-display\"><span class=\"katex\"><span class=\"katex-mathml\">"
            + "<math><semantics><annotation encoding=\"application/x-tex\">E = mc^2</annotation>"
            + "</semantics></math></span><span class=\"katex-html\">E=mc2</span></span></span>"
        let html = "<h2>Formula</h2><p>Inline \(inlineMath) works.</p>\(displayMath)"
        XCTAssertEqual(
            HtmlToMarkdown.convertIfStructured(html),
            "## Formula\n\nInline $x^2 + y_1$ works.\n\n$$\nE = mc^2\n$$"
        )
    }

    func testPreWithDivAndBrLinesAndTaskCheckboxes() {
        let html = """
            <pre data-language="ts"><div>const a = 1;</div><div>const b = 2;</div></pre>
            <ul>
              <li><input type="checkbox" checked> Done task</li>
              <li><input type="checkbox"> Open task</li>
            </ul>
            """
        XCTAssertEqual(
            HtmlToMarkdown.convertIfStructured(html),
            "```ts\nconst a = 1;\nconst b = 2;\n```\n\n- [x] Done task\n- [ ] Open task"
        )
    }

    func testInlineFormulaIsEnoughToConvertButOrdinaryCodePasteIsPlain() {
        XCTAssertEqual(
            HtmlToMarkdown.convertIfStructured(#"<p>Let <span class="katex"><math><annotation encoding="application/x-tex">x_1</annotation></math><span class="katex-html">x1</span></span> vary</p>"#),
            "Let $x_1$ vary"
        )
        XCTAssertNil(HtmlToMarkdown.convertIfStructured("<span style='color: red'>let a = 1</span>"))
    }

    func testCodePasteKeepsLineBreaksAndEmbeddedFences() {
        let html = "<pre><code class='language-md'>first<br>\u{60}\u{60}\u{60}<br><br><br>last</code></pre>"
        let fence = String(repeating: "\u{60}", count: 4)
        XCTAssertEqual(HtmlToMarkdown.convertIfStructured(html), "\(fence)md\nfirst\n\u{60}\u{60}\u{60}\n\n\nlast\n\(fence)")
    }

    func testPastingMultipleCodeNodesAndLineSpansKeepsEveryLine() {
        for rows in [
            "<code>a</code><br><code>b</code>", "<span class='line'>a</span><span class='line'>b</span>",
        ] {
            XCTAssertEqual(HtmlToMarkdown.convertIfStructured("<pre>\(rows)</pre>"), "```\na\nb\n```")
        }
    }
}
