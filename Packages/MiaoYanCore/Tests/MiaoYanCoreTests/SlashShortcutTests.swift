import Foundation
import XCTest

@testable import MiaoYanCore

final class SlashShortcutTests: XCTestCase {
    func testActiveQueryAtLineStartAndAfterSpace() {
        let bare = "/" as NSString
        XCTAssertEqual(
            SlashShortcut.activeQuery(in: bare, caret: 1),
            SlashQuery(slashLocation: 0, replaceRange: NSRange(location: 0, length: 1), query: "")
        )

        let prefix = "hello /tab" as NSString
        XCTAssertEqual(
            SlashShortcut.activeQuery(in: prefix, caret: prefix.length),
            SlashQuery(slashLocation: 6, replaceRange: NSRange(location: 6, length: 4), query: "tab")
        )

        let indented = "  /time" as NSString
        XCTAssertEqual(
            SlashShortcut.activeQuery(in: indented, caret: indented.length),
            SlashQuery(slashLocation: 2, replaceRange: NSRange(location: 2, length: 5), query: "time")
        )
    }

    func testActiveQuerySkipsURLsPathsAndCode() {
        for sample in [
            "https://miaoyan.app/table",
            "2026/12",
            "foo/bar",
            "/i/photo",
            "`/table",
            "```swift\n/table",
            "~~~\n/table",
        ] {
            let ns = sample as NSString
            XCTAssertNil(SlashShortcut.activeQuery(in: ns, caret: ns.length), "should skip: \(sample)")
        }
    }

    func testCandidatesRanking() {
        XCTAssertEqual(SlashShortcut.candidates(matching: ""), SlashCommand.allCases)
        XCTAssertEqual(SlashShortcut.candidates(matching: "t"), [.table, .task, .time, .plantuml])
        XCTAssertEqual(SlashShortcut.candidates(matching: "ta"), [.table, .task])
        XCTAssertEqual(SlashShortcut.candidates(matching: "TABLE"), [.table])
        XCTAssertEqual(SlashShortcut.candidates(matching: "map"), [.markmap])
        XCTAssertEqual(SlashShortcut.candidates(matching: "zzz"), [])
    }

    func testCompletionEditSelectsFirstHeaderAndReplacesQuery() throws {
        let note = "intro\n/tab" as NSString
        let query = try XCTUnwrap(SlashShortcut.activeQuery(in: note, caret: note.length))
        let strings = SlashTemplateStrings(tableHeaders: ["Col 1", "Col 2"])
        let edit = SlashShortcut.completionEdit(for: .table, query: query, strings: strings)

        XCTAssertEqual(edit.range, NSRange(location: 6, length: 4))
        let result = note.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        XCTAssertTrue(result.hasPrefix("intro\n| Col 1 | Col 2 |\n"))
        XCTAssertEqual(result.substring(with: edit.selection), "Col 1")
    }

    func testTimeExpansionUsesFixedFormat() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let tz = TimeZone(secondsFromGMT: 0)!
        let expanded = SlashShortcut.expansion(for: .time, now: date, timeZone: tz)
        XCTAssertEqual(expanded.content, "2023-11-14 22:13:20")
        XCTAssertEqual(expanded.cursorOffset, 19)
        XCTAssertEqual(expanded.cursorLength, 0)
    }

    func testImgAndVideoCursorInsideSrcAttribute() {
        let img = SlashShortcut.expansion(for: .img)
        XCTAssertEqual(img.content, "<img src=\"\" width=\"800\">")
        XCTAssertEqual(img.cursorOffset, 10)
        XCTAssertEqual(img.cursorLength, 0)

        let video = SlashShortcut.expansion(for: .video)
        XCTAssertTrue(video.content.contains("<source src=\"\" type=\"video/mp4\">"))
        let inserted = (video.content as NSString).replacingCharacters(
            in: NSRange(location: video.cursorOffset, length: video.cursorLength),
            with: "demo.mp4"
        )
        XCTAssertTrue(inserted.contains("<source src=\"demo.mp4\" type=\"video/mp4\">"))
    }

    func testBlockCompletionIsolatesMidLineAndFollowingTextWhileInlineStaysInline() throws {
        let midLine = "See /table\nNext line" as NSString
        let query = try XCTUnwrap(SlashShortcut.activeQuery(in: midLine, caret: 10))
        let edit = SlashShortcut.completionEdit(for: .table, query: query, in: midLine)
        let result = midLine.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        XCTAssertTrue(result.hasPrefix("See\n\n| Column 1 |"), result as String)
        XCTAssertTrue(result.contains("\n\nNext line"), result as String)
        XCTAssertEqual(result.substring(with: edit.selection), "Column 1")

        let inline = "Updated /time now" as NSString
        let inlineQuery = try XCTUnwrap(SlashShortcut.activeQuery(in: inline, caret: 13))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let tz = TimeZone(secondsFromGMT: 0)!
        let inlineEdit = SlashShortcut.completionEdit(for: .time, query: inlineQuery, in: inline, now: date, timeZone: tz)
        let inlineResult = inline.replacingCharacters(in: inlineEdit.range, with: inlineEdit.replacement)
        XCTAssertEqual(inlineResult, "Updated 2023-11-14 22:13:20 now")
    }

    func testABlockInACRLFNoteUsesItsLineEndings() throws {
        let note = "See /mermaid\r\nNext line" as NSString
        let query = try XCTUnwrap(SlashShortcut.activeQuery(in: note, caret: 12))
        let edit = SlashShortcut.completionEdit(for: .mermaid, query: query, in: note)
        let result = note.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        XCTAssertTrue(result.hasPrefix("See\r\n\r\n```mermaid\r\n"), result as String)
        XCTAssertTrue(result.hasSuffix("```\r\n\r\nNext line"), result as String)
        XCTAssertFalse(result.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "one kind of line ending")
        XCTAssertEqual(result.substring(with: edit.selection), "Start")
    }

    /// The marker went on a line of its own above the block: `-` under a
    /// paragraph is a heading's underline, and `- [ ]` an empty task.
    func testABlockTypedAfterAMarkerTakesItsPlace() throws {
        let table = SlashShortcut.expansion(for: .table, strings: SlashTemplateStrings(tableHeaders: ["A"])).content
        let tasks = ["- [ ] Task 1", "- [ ] Task 2", "- [x] Finished task"]
        struct Case {
            let body: String
            let command: SlashCommand
            let expected: String
            init(_ body: String, _ command: SlashCommand, _ expected: String) { (self.body, self.command, self.expected) = (body, command, expected) }
        }
        let cases = [
            Case("Intro\n- /table", .table, "Intro\n\n" + table),
            Case("- one\n1. /table\n- two", .table, "- one\n\n" + table + "\n\n- two"),
            Case("- one\n\n  - /table\n\nend", .table, "- one\n\n" + table + "\n\nend"),
            Case("- /table words", .table, table + "\n\n words"),
            Case("- [ ] /task", .task, tasks.joined(separator: "\n")),
            Case("- [ ] a\n- [ ] /task\n- [ ] b", .task, "- [ ] a\n" + tasks.joined(separator: "\n") + "\n- [ ] b"),
            Case("- a\n  - /task\nend", .task, "- a\n  " + tasks.joined(separator: "\n  ") + "\n\nend"),
            Case("> q\n> /table\n> r", .table, "> q\n>\n> " + table.replacingOccurrences(of: "\n", with: "\n> ") + "\n>\n> r"),
            Case("> - /task", .task, "> " + tasks.joined(separator: "\n> ")),
            Case("> q\r\n> /table\r\n> r", .table, "> q\r\n>\r\n> " + table.replacingOccurrences(of: "\n", with: "\r\n> ") + "\r\n>\r\n> r"),
        ]
        for item in cases {
            let (body, command) = (item.body, item.command)
            let note = body as NSString
            let caret = NSMaxRange(note.range(of: "/" + command.rawValue))
            let query = try XCTUnwrap(SlashShortcut.activeQuery(in: note, caret: caret), body)
            let edit = SlashShortcut.completionEdit(
                for: command, query: query, in: note, strings: SlashTemplateStrings(tableHeaders: ["A"]))
            let result = note.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
            XCTAssertEqual(result as String, item.expected, body)
            XCTAssertEqual(result.substring(with: edit.selection), command == .table ? "A" : "Task 1", body)
        }
    }
}
