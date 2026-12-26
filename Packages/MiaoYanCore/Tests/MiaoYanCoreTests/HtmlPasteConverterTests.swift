import XCTest

@testable import MiaoYanCore

final class HtmlPasteConverterTests: XCTestCase {
    func testDisplayMathInsideParagraphAndNumberedList() {
        let html = #"<p>Answer<span class="katex-display" data-tex="a_1 + b"></span></p><ol start="3"><li>Three<li>Four</ol>"#
        XCTAssertEqual(HtmlPasteConverter.convertIfStructured(html), "Answer\n\n$$\na_1 + b\n$$\n\n3. Three\n4. Four")
    }

    func testWordSelectionStartingInsideAListRetainsBothLevels() {
        let html = "<p style='mso-list:l0 level2 lfo1'>Child</p><p style='mso-list:l0 level1 lfo1'>Next</p>"
        XCTAssertEqual(HtmlPasteConverter.convertIfStructured(html), "- Child\n\n- Next")
    }

    func testInlineCodeContainingBackticksCanBePastedAsCode() {
        XCTAssertEqual(HtmlPasteConverter.convert("<p><code>a``b</code></p>"), "```a``b```")
    }

    func testVeryDeepClipboardHTMLFallsBackToPlainText() {
        let nested = String(repeating: "<div>", count: 2_000)
        XCTAssertNil(HtmlPasteConverter.convertIfStructured("<h1>Heading</h1>" + nested + "body"))
    }
}
