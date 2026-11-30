import MiaoYanCore
import XCTest

final class WikilinkEditingTests: XCTestCase {
    func testActiveQueryDetectsOpenBracketsAndPairedClosers() {
        let plain = "See [[Proj" as NSString
        let q1 = WikilinkEditing.activeQuery(in: plain, caret: plain.length)
        XCTAssertEqual(
            q1,
            WikilinkEditing.ActiveQuery(
                openLocation: 4, replaceRange: NSRange(location: 4, length: 6), query: "Proj"))

        let paired = "See [[Proj]] next" as NSString
        let q2 = WikilinkEditing.activeQuery(in: paired, caret: 10)
        XCTAssertEqual(
            q2,
            WikilinkEditing.ActiveQuery(
                openLocation: 4, replaceRange: NSRange(location: 4, length: 8), query: "Proj"))

        let edit = WikilinkEditing.completionEdit(for: "Project Plan", query: q2!)
        XCTAssertEqual(paired.replacingCharacters(in: edit.range, with: edit.replacement), "See [[Project Plan]] next")
        XCTAssertEqual(edit.selection, NSRange(location: 20, length: 0))
    }

    func testActiveQueryRejectsAliasCodeAndEscapes() {
        let afterPipe = "See [[Project|al" as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: afterPipe, caret: afterPipe.length))

        let inlineCode = "Use `[[NotLink" as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: inlineCode, caret: inlineCode.length))

        let fenced = "```\n[[InFence\n```" as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: fenced, caret: 13))

        let escaped = #"Escaped \[[Literal"# as NSString
        XCTAssertNil(WikilinkEditing.activeQuery(in: escaped, caret: escaped.length))
    }

    func testRankCandidatesOrdersPrefixSubstringAndFuzzyWhileSkippingSelf() {
        let titles = ["Current Note", "Weekly Review", "MiaoYan Plan", "Plan Archive", "Design"]
        XCTAssertEqual(
            WikilinkEditing.rankCandidates(titles: titles, query: "", excluding: "Current Note", limit: 3),
            ["Weekly Review", "MiaoYan Plan", "Plan Archive"])
        XCTAssertEqual(
            WikilinkEditing.rankCandidates(titles: titles, query: "plan", excluding: "Current Note"),
            ["Plan Archive", "MiaoYan Plan"])
        XCTAssertEqual(
            WikilinkEditing.rankCandidates(titles: titles, query: "mp", excluding: "Current Note"),
            ["MiaoYan Plan"])
    }

    func testRewriteRenamedTargetPreservesAliasesCRLFAndSkipsCode() {
        let source =
            "Read [[Old Plan]] and [[Old Plan|roadmap]], keep `[[Old Plan]]`.\r\n"
            + "```\r\n[[Old Plan]]\r\n```\r\n"
            + "Leave [[Other Note]] untouched.\r\n"
        let rewritten = WikilinkEditing.rewriteRenamedTarget(in: source, from: "Old Plan", to: "New Plan")
        XCTAssertEqual(
            rewritten,
            "Read [[New Plan]] and [[New Plan|roadmap]], keep `[[Old Plan]]`.\r\n"
                + "```\r\n[[Old Plan]]\r\n```\r\n"
                + "Leave [[Other Note]] untouched.\r\n")
        XCTAssertNil(WikilinkEditing.rewriteRenamedTarget(in: source, from: "Missing", to: "New Plan"))
    }
}
