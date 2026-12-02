import XCTest

@testable import MiaoYan

/// Preview checkboxes send the source line of their task item; the app has to
/// find that line again in the full note, frontmatter included.
final class CheckboxToggleTests: XCTestCase {

    private func marker(_ text: String, line: Int) -> String? {
        HandlerCheckbox.taskMarkerRange(in: text, bodyLine: line).map { (text as NSString).substring(with: $0) }
    }

    func testFrontmatterLinesAreAddedBack() {
        let text = "---\ntitle: x\n---\n- [ ] first\n- [x] second\n"
        XCTAssertEqual(marker(text, line: 1), " ")
        XCTAssertEqual(marker(text, line: 2), "x")
        let range = HandlerCheckbox.taskMarkerRange(in: text, bodyLine: 2)
        XCTAssertEqual(range.map { (text as NSString).lineRange(for: $0) }.map { (text as NSString).substring(with: $0) }, "- [x] second\n")
    }

    func testEveryListMarkerAndCRLFIsFound() {
        XCTAssertEqual(marker("* [ ] star", line: 1), " ")
        XCTAssertEqual(marker("+ [X] plus", line: 1), "X")
        XCTAssertEqual(marker("1. [ ] numbered", line: 1), " ")
        XCTAssertEqual(marker("intro\r\n- [ ] crlf", line: 2), " ")
    }

    /// Text pasted from the web can carry U+2028; cmark does not end a line
    /// there, so the preview's line 2 is the task below it.
    func testUnicodeLineSeparatorsDoNotShiftTheLine() {
        XCTAssertEqual(marker("intro\u{2028}still intro\n- [x] task", line: 2), "x")
        XCTAssertEqual(marker("a\u{2029}b\u{0085}c\n- [ ] task", line: 2), " ")
    }

    func testALineThatIsNotATaskIsLeftAlone() {
        XCTAssertNil(marker("plain line\n- [ ] task", line: 1))
        XCTAssertNil(marker("- [ ] task", line: 5), "a line past the end finds nothing")
    }

    func testTaskItemsCarryTheirSourceLine() throws {
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: "```\n- [ ] code\n```\n\n* [ ] real", useGithubLineBreak: false))
        XCTAssertTrue(html.contains(#"<li data-sourcepos="5:"#), "the rendered task item names line 5")
    }

    /// An item that is only `[ ]` or `[x]` is drawn as a checkbox, as in
    /// Obsidian; `[]` without the space and items with text keep the usual rules.
    func testEmptyTaskItemsRenderAsCheckboxes() throws {
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: "- [ ]\n- [x]\n- []\n- [ ] milk", useGithubLineBreak: false))
        XCTAssertTrue(html.contains(#"<li data-sourcepos="1:1-1:5"><input type="checkbox" disabled="" /></li>"#), html)
        XCTAssertTrue(html.contains(#"<li data-sourcepos="2:1-2:5"><input type="checkbox" checked="" disabled="" /></li>"#), html)
        XCTAssertTrue(html.contains(#">[]</li>"#), "no space inside the brackets stays text")
        XCTAssertTrue(html.contains(#"<input type="checkbox" disabled="" /> milk</li>"#))
        XCTAssertEqual(HandlerCheckbox.taskMarkerRange(in: "- [ ]\n- [x]", bodyLine: 2).map { ("- [ ]\n- [x]" as NSString).substring(with: $0) }, "x")
    }

    func testEmptyTaskItemInALooseListRendersAsCheckbox() throws {
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: "- [ ]\n\n- [x]\n", useGithubLineBreak: false))
        XCTAssertFalse(html.contains("[ ]"), html)
        XCTAssertFalse(html.contains("[x]"), html)
    }

    /// A blank line makes the list loose; each box goes inside its item's <p>.
    func testATaskBoxInALooseListGoesInsideItsParagraph() throws {
        let html = try XCTUnwrap(renderMarkdownHTML(markdown: "- [x] done\n  - [ ] child\n\n- [ ] todo", useGithubLineBreak: false))
        XCTAssertTrue(html.contains(#"<li data-sourcepos="1:1-3:0"><p data-sourcepos="1:7-1:10"><input type="checkbox" checked="" disabled="" /> done</p>"#), html)
        XCTAssertTrue(html.contains(#"<li data-sourcepos="2:3-3:0"><input type="checkbox" disabled="" /> child</li>"#), "a tight sublist is left as it was")
    }

    @MainActor
    func testDirectSourceEditorCheckboxHitRectMatchesOnlyBracketBox() throws {
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 120))
        editor.string = "- [ ] ship step three\n"
        let container = try XCTUnwrap(editor.textContainer)
        let manager = try XCTUnwrap(editor.layoutManager)
        manager.ensureLayout(for: container)

        let boxGlyphs = manager.glyphRange(forCharacterRange: NSRange(location: 2, length: 3), actualCharacterRange: nil)
        let boxRect = manager.boundingRect(forGlyphRange: boxGlyphs, in: container)
        let center = NSPoint(x: boxRect.midX, y: boxRect.midY)
        XCTAssertTrue(editor.isPointingAtTaskCheckbox(center, index: 3, manager: manager, container: container))

        let farRight = NSPoint(x: boxRect.maxX + 80, y: boxRect.midY)
        let farIndex = manager.characterIndex(for: farRight, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        XCTAssertFalse(editor.isPointingAtTaskCheckbox(farRight, index: farIndex, manager: manager, container: container))
    }

    /// The hover remembers the box it last read, and forgets it once the
    /// text changes: a fence typed above turns the box into code.
    @MainActor
    func testTheHoveredBoxIsReadAgainAfterAnEdit() throws {
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 160))
        editor.string = "abc\n- [ ] ship\n"
        editor.textStorage?.delegate = editor.textStorage
        let container = try XCTUnwrap(editor.textContainer)
        let manager = try XCTUnwrap(editor.layoutManager)
        func pointsAtBox(at location: Int) -> Bool {
            manager.ensureLayout(for: container)
            let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: location, length: 3), actualCharacterRange: nil)
            let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
            return editor.isPointingAtTaskCheckbox(NSPoint(x: rect.midX, y: rect.midY), index: location + 1, manager: manager, container: container)
        }
        XCTAssertTrue(pointsAtBox(at: 6))
        XCTAssertTrue(pointsAtBox(at: 6), "the remembered box")
        // Same length, same offset: only the edit tells the box is now code.
        editor.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 3), with: "```")
        XCTAssertFalse(pointsAtBox(at: 6), "a box inside a fence is code")
        editor.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 3), with: "abc")
        XCTAssertTrue(pointsAtBox(at: 6))
    }
}
