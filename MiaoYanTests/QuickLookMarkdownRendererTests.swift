import XCTest

final class QuickLookMarkdownRendererTests: XCTestCase {
    func testRendersWarmPaperHTMLWithGFMAndStats() {
        let markdown = """
            ---
            title: Architecture Notes
            ---

            # MiaoYan Quick Look

            Read *中文强调* and ==highlights== cleanly.

            | Column | Value |
            | --- | --- |
            | Theme | Warm Paper |

            - [x] Tables
            - [ ] Pending
            """

        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: "Architecture Notes")

        XCTAssertTrue(html.contains("#FDFCF9"))
        XCTAssertTrue(html.contains("#1E1D1B"))
        XCTAssertTrue(html.contains("<details class=\"ql-frontmatter\">"))
        XCTAssertTrue(html.contains("title: Architecture Notes"))
        XCTAssertTrue(html.contains("<em lang=\"zh\">中文强调</em>"))
        XCTAssertTrue(html.contains("<mark>highlights</mark>"))
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("type=\"checkbox\""))
        XCTAssertTrue(html.contains("ql-footer"))
    }

    func testTransformsGitHubAlertsAndEscapesRawHTMLScripts() {
        let markdown = """
            > [!TIP]
            > Press Space in Finder to preview Markdown.

            <script>alert("xss")</script>

            Inline `==code==` stays literal.
            """

        let html = QuickLookMarkdownRenderer.renderDocument(markdown: markdown, title: "Safety")

        XCTAssertTrue(html.contains("markdown-alert-tip"))
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("<code>==code==</code>"))
    }
}
