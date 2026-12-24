import XCTest

@testable import MiaoYanCore

final class NoteOutlineTests: XCTestCase {
    private func titles(_ markdown: String) -> [String] {
        NoteOutline.headings(in: markdown).map { "\($0.level) \($0.title)" }
    }

    func testHeadingsLeaveOutFrontmatterCodeAndFormulas() {
        let markdown = """
            ---
            title: Plan
            # a comment in the frontmatter
            ---
            # One

            ```sh
            # not a heading
            ```

            ~~~
            ## nor this
            ~~~

            $$
            # nor this
            $$

                # indented code

            ## Two ##
            #tag is not a heading
            ####### seven marks
            ###### Six
            """
        XCTAssertEqual(titles(markdown), ["1 One", "2 Two", "6 Six"])
    }

    func testAHeadingKnowsItsPlaceInTheTextAndInThePreview() throws {
        for ending in ["\n", "\r\n"] {
            let markdown = ["---", "a: b", "---", "# One", "", "text", "", "  ## Two"].joined(separator: ending)
            let headings = NoteOutline.headings(in: markdown)
            XCTAssertEqual(headings.map(\.line), [3, 7])
            XCTAssertEqual(headings.map(\.bodyLine), [1, 5])
            let two = try XCTUnwrap(headings.last)
            XCTAssertEqual((markdown as NSString).substring(from: two.offset), "Two")
        }
    }

    func testAnUnderlinedParagraphIsAHeadingAndARuleIsNot() {
        XCTAssertEqual(titles("Title\n=====\n\ntwo lines\nof it\n---\n\ntext\n\n---\n\nmore"), ["1 Title", "2 two lines of it"])
        XCTAssertEqual(titles("- item\n---\n\n> quote\n---\n\n| a |\n---\n\n1. one\nmore\n---\n\n<div>\n---"), [])
        XCTAssertEqual(titles("| a | b |\n|---|---|\n| 1 | 2 |\n\n*word* first\n---"), ["2 word first"])
    }

    func testATitleReadsAsThePreviewShowsIt() {
        XCTAssertEqual(
            titles("# **Bold** and _soft_ `__init__`\n## [Link](https://x.y) to my_file_name\n### [[Note|Label]] ==mark== 1\\. <br>\n# ![logo](a.png)"),
            ["1 Bold and soft __init__", "2 Link to my_file_name", "3 Label mark 1.", "1 logo"])
        XCTAssertEqual(titles("# \n#\n## **"), [], "a heading with no words has no row")
    }

    func testTheSectionIsTheLastHeadingAtOrAboveThePlace() {
        let headings = NoteOutline.headings(in: "intro\n\n# One\ntext\n## Two\ntext")
        XCTAssertNil(NoteOutline.section(atOffset: 6, in: headings))
        XCTAssertEqual(NoteOutline.section(atOffset: 7, in: headings), 0, "before the marks of its own line")
        XCTAssertEqual(NoteOutline.section(atOffset: 17, in: headings), 0)
        XCTAssertEqual(NoteOutline.section(atOffset: 18, in: headings), 1)
        XCTAssertNil(NoteOutline.section(atBodyLine: 2, in: headings))
        XCTAssertEqual(NoteOutline.section(atBodyLine: 4, in: headings), 0)
        XCTAssertEqual(NoteOutline.section(atBodyLine: 99, in: headings), 1)
        XCTAssertNil(NoteOutline.section(atOffset: 5, in: []))
    }
}
