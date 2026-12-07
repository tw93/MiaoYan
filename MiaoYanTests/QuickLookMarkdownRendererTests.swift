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
}
