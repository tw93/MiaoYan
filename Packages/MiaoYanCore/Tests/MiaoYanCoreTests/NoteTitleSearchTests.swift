import XCTest

@testable import MiaoYanCore

final class NoteTitleSearchTests: XCTestCase {
    private func found(_ query: String, in titles: [String], limit: Int = 20) -> [String] {
        NoteTitleSearch(titles: titles).matches(for: query, limit: limit).map { titles[$0] }
    }

    func testTheKindOfMatchDecidesTheOrder() {
        let titles = ["pxlxaxn", "airplane", "my plan", "planning", "plan", "nothing"]
        XCTAssertEqual(found("plan", in: titles), ["plan", "planning", "my plan", "airplane", "pxlxaxn"])
    }

    func testNothingTypedKeepsTheGivenOrder() {
        XCTAssertEqual(found("", in: ["b", "a", "c"], limit: 2), ["b", "a"])
        XCTAssertEqual(found("  ", in: ["b", "a"]), ["b", "a"])
    }

    func testEqualMatchesPutTheShorterThenTheRecentFirst() {
        XCTAssertEqual(found("no", in: ["notes long", "note b", "note a"]), ["note b", "note a", "notes long"])
    }

    func testCaseAndAccentsDoNotMatter() {
        XCTAssertEqual(found("CAFE", in: ["Le Café", "tea"]), ["Le Café"])
        XCTAssertEqual(found("résumé", in: ["Resume 2026"]), ["Resume 2026"])
    }

    func testChineseTitlesMatchByAnyPart() {
        let titles = ["杭州旅行计划", "旅行清单", "旅途中的行李"]
        XCTAssertEqual(found("旅行", in: titles), ["旅行清单", "杭州旅行计划", "旅途中的行李"])
    }

    func testWordsMatchInAnyOrder() {
        XCTAssertEqual(found("lake trip", in: ["Trip to the lake", "Trip"]), ["Trip to the lake"])
    }

    /// A word start later in the title counts, though the letters also stand
    /// inside an earlier word.
    func testAWordStartAfterAPlainPartCounts() {
        XCTAssertEqual(found("art", in: ["xart", "smart art"]), ["smart art", "xart"])
    }

    func testTwoNotesWithOneTitleAreBothFound() {
        XCTAssertEqual(NoteTitleSearch(titles: ["Log", "Other", "Log"]).matches(for: "log", limit: 9), [0, 2])
    }
}
