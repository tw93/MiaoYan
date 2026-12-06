import CoreGraphics
import XCTest

final class QuickLookThumbnailRendererTests: XCTestCase {
    func testParsesMarkdownBlocksAndStripsFrontmatter() {
        let markdown = """
            ---
            title: Thumbnail Sample
            ---

            # MiaoYan Title

            Hello **world** with [link](https://miaoyan.app) and ==highlight==.

            > A quiet quote

            > [!TIP]
            > Works offline.

            - [x] Done item
            - [ ] Todo item

            ```swift
            let value = 1
            ```
            """

        let blocks = QuickLookThumbnailRenderer.parseBlocks(markdown)

        XCTAssertEqual(blocks.first, .heading(level: 1, text: "MiaoYan Title"))
        XCTAssertTrue(blocks.contains(.paragraph("Hello world with link and highlight.")))
        XCTAssertTrue(blocks.contains(.quote("A quiet quote")))
        XCTAssertTrue(blocks.contains(.alert(kind: "tip", title: "Tip", body: "Works offline.")))
        XCTAssertTrue(blocks.contains(.task(checked: true, text: "Done item")))
        XCTAssertTrue(blocks.contains(.task(checked: false, text: "Todo item")))
        XCTAssertTrue(blocks.contains(.code(["let value = 1"])))
    }

    func testRendersWarmPaperThumbnailImageAtSmallAndLargeSizes() {
        let markdown = """
            # 妙言缩略图测试

            这是一段用于验证 Finder 暖纸色缩略图绘制的文本。

            - [x] 暖纸背景 `#FDFCF9`
            - [x] 松绿勾选框 `#1C5D33`
            """

        let smallSize = QuickLookThumbnailRenderer.paperSize(maximumSize: CGSize(width: 64, height: 64))
        let largeSize = QuickLookThumbnailRenderer.paperSize(maximumSize: CGSize(width: 400, height: 520))

        XCTAssertLessThanOrEqual(smallSize.width, 64)
        XCTAssertLessThanOrEqual(smallSize.height, 64)
        XCTAssertEqual(largeSize.height, 520)

        let smallImage = QuickLookThumbnailRenderer.renderImage(markdown: markdown, size: smallSize, scale: 2)
        let largeImage = QuickLookThumbnailRenderer.renderImage(markdown: markdown, size: largeSize, scale: 2)

        XCTAssertNotNil(smallImage)
        XCTAssertNotNil(largeImage)
        XCTAssertEqual(largeImage?.height, 1040)
    }
}
