import UniformTypeIdentifiers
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

    func testEmbedsLocalRelativeImagesAndBlocksParentTraversal() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ql-img-test-\(UUID().uuidString)", isDirectory: true)
        let noteDir = tempRoot.appendingPathComponent("notes", isDirectory: true)
        let assetsDir = noteDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let localPic = assetsDir.appendingPathComponent("shot.png")
        let secretPic = tempRoot.appendingPathComponent("secret.png")
        try pngBytes.write(to: localPic)
        try pngBytes.write(to: secretPic)

        let noteURL = noteDir.appendingPathComponent("demo.md")
        let markdown = """
            ![local](assets/shot.png)
            ![missing](assets/missing.png)
            ![escape](../secret.png)
            ![remote](https://miaoyan.app/logo.png)
            """

        let rendered = QuickLookMarkdownRenderer.render(
            markdown: markdown,
            title: "Images",
            documentURL: noteURL
        )

        XCTAssertEqual(rendered.attachments.count, 1)
        XCTAssertEqual(rendered.attachments.first?.contentType, UTType.png)
        XCTAssertEqual(rendered.attachments.first?.data, pngBytes)
        XCTAssertTrue(rendered.html.contains("src=\"cid:ql-img-0\""))
        XCTAssertTrue(rendered.html.contains("class=\"ql-img-pill\""))
        XCTAssertTrue(rendered.html.contains("missing · assets/missing.png"))
        XCTAssertTrue(rendered.html.contains("src=\"../secret.png\""))
        XCTAssertTrue(rendered.html.contains("src=\"https://miaoyan.app/logo.png\""))
    }
}
