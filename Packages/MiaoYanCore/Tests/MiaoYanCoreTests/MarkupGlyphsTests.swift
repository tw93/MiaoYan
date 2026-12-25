import XCTest

@testable import MiaoYanCore

final class MarkupGlyphsTests: XCTestCase {
    /// `text` with every character outside the markup face as a dot.
    private func marks(_ text: String) -> String {
        let ns = text as NSString
        let ranges = MarkupGlyphs.ranges(in: ns, range: NSRange(location: 0, length: ns.length))
        return (0..<ns.length).map { index in
            ranges.contains { NSLocationInRange(index, $0) } ? ns.substring(with: NSRange(location: index, length: 1)) : "."
        }.joined()
    }

    func testMarkupTakesItsFaceWhetherOrNotItIsClosed() {
        XCTAssertEqual(marks("- **ab"), "-.**..")
        XCTAssertEqual(marks("- **ab**"), "-.**..**")
        XCTAssertEqual(marks("[a](b_c) `d`"), "[.]......`.`")
        XCTAssertEqual(marks("a_b ~c~ ==d== 1. x"), "..................")
    }

    func testAQuoteADashAndAPlusOnlyCountAtTheStartOfALine() {
        XCTAssertEqual(marks("> > - a - b > c"), ">.>.-..........")
        XCTAssertEqual(marks("a-b\n--- x\n + y"), "....---....+..")
    }

    func testAnswersAreTheSameForEveryBeginningOfALine() {
        let line = "> - [x] **a** `b*` # c-d [e](f) > *"
        let whole = marks(line)
        for length in 0...line.count {
            XCTAssertEqual(marks(String(line.prefix(length))), String(whole.prefix(length)))
        }
    }

    func testARangeInsideTheTextKnowsWhetherItStartsALine() {
        let text = "a\n- b" as NSString
        XCTAssertEqual(MarkupGlyphs.ranges(in: text, range: NSRange(location: 2, length: 3)), [NSRange(location: 2, length: 1)])
        XCTAssertEqual(MarkupGlyphs.ranges(in: "a- b" as NSString, range: NSRange(location: 1, length: 3)), [])
    }
}
