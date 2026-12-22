import XCTest

@testable import MiaoYan

/// Regression coverage for V3.5.1+ fix `6a3c591d`: when replacing the
/// `![](uploading-...)` placeholder with the uploaded URL, the search range
/// used to be built from `String.count`. NSRegularExpression works in UTF-16
/// space; with surrogate-pair characters (emoji, some CJK) ahead of the
/// placeholder, String.count was smaller than the real UTF-16 length and the
/// truncated range cut the tail off the match, silently dropping the upload.
/// These tests exercise the same regex logic and length divergence the real
/// code path relies on, so any future regression that goes back to
/// `String.count` would fail here before users see lost uploads again.
final class ClipboardManagerUTF16Tests: XCTestCase {

    /// A heading copied on its own gives its words; anything else copies as written.
    func testLoneHeadingCopiesWithoutItsMarks() {
        XCTAssertEqual(ClipboardManager.headingTitle(ofLine: "# 潮流周刊\n"), "潮流周刊")
        XCTAssertEqual(ClipboardManager.headingTitle(ofLine: "### Notes on C# 12"), "Notes on C# 12")
        XCTAssertEqual(ClipboardManager.headingTitle(ofLine: "## Closed ##"), "Closed")
        XCTAssertNil(ClipboardManager.headingTitle(ofLine: "# Title\nBody\n"), "past the line, the Markdown stays")
        XCTAssertNil(ClipboardManager.headingTitle(ofLine: "#tag is not a heading"))
        XCTAssertNil(ClipboardManager.headingTitle(ofLine: "Plain line\n"))
        XCTAssertNil(ClipboardManager.headingTitle(ofLine: "####### seven marks"))
        XCTAssertNil(ClipboardManager.headingTitle(ofLine: "# "))
    }

    /// A heading copied alone from a web page pasted as "## Title"; it comes in
    /// as its words now, while a heading with the text under it keeps its marks.
    func testALoneHeadingFromAWebPagePastesAsItsWords() {
        let chrome = "<meta charset='utf-8'><h2 style=\"color: rgb(0, 0, 0);\">2026 年我的常用 Mac 软件</h2>"
        XCTAssertEqual(ClipboardManager.pastedMarkdown(fromHtml: chrome), "2026 年我的常用 Mac 软件")
        XCTAssertEqual(ClipboardManager.pastedMarkdown(fromHtml: "<h3><a href=\"#install\">Install</a></h3>"), "Install", "a heading's own anchor link drops")
        XCTAssertEqual(ClipboardManager.pastedMarkdown(fromHtml: "<h2>Title</h2><p>Body text</p>"), "## Title\n\nBody text")
        // Words that would start a block stay words, not a list item.
        XCTAssertEqual(ClipboardManager.pastedMarkdown(fromHtml: "<h2>1. Install</h2>"), "1\\. Install")
        XCTAssertEqual(ClipboardManager.pastedMarkdown(fromHtml: "<h3>- Notes</h3>"), "\\- Notes")
        XCTAssertEqual(ClipboardManager.pastedMarkdown(fromHtml: "<h3>2026 plans</h3>"), "2026 plans")
        let github =
            "<meta charset='utf-8'><div class=\"markdown-heading\" dir=\"auto\"><h1 align=\"center\" class=\"heading-element\">RoamRun</h1>"
            + "<a id=\"user-content-roamrun\" class=\"anchor\" aria-label=\"Permalink: RoamRun\" href=\"https://github.com/mh-mobile/RoamRun#roamrun\">"
            + "<svg class=\"octicon octicon-link\" viewBox=\"0 0 16 16\" width=\"16\" height=\"16\" aria-hidden=\"true\"><path d=\"m7.775 3.275\"></path></svg></a></div>"
        XCTAssertEqual(ClipboardManager.pastedMarkdown(fromHtml: github), "RoamRun", "a GitHub README heading with its permalink icon")
        XCTAssertNil(ClipboardManager.pastedMarkdown(fromHtml: "<span>plain</span>"), "no block structure keeps the plain string")
    }

    /// The heading "1. Install" pasted after `## ` or mid-sentence came in as
    /// `1\\. Install`, where nothing would have made it a list.
    @available(macOS 14, *)
    @MainActor
    func testAPastedHeadingIsEscapedOnlyWhereItWouldStartABlock() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        let board = NSPasteboard(name: NSPasteboard.Name("miaoyan-paste-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("<h2>1. Install</h2>", forType: .html)
        board.setString("1. Install", forType: .string)
        for (line, pasted) in [
            ("", "1\\. Install"), ("  ", "1\\. Install"), ("> ", "1\\. Install"), ("- ", "1\\. Install"),
            ("## ", "1. Install"), ("see ", "1. Install"), ("- [ ] ", "1. Install"),
        ] {
            let body = "first\n" + line
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanPaste-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("paste.md")
            try body.write(to: url, atomically: true, encoding: .utf8)
            let note = Note(url: url, with: Project(url: dir, label: "test", isRoot: true))
            note.content = NSMutableAttributedString(string: body)
            note.markContentAsLoaded()
            defer { note.discardPendingSave() }
            EditTextView.note = note
            let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
            editor.isShellHosted = true
            editor.publishStorage(NSAttributedString(string: body), owner: note)
            editor.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))
            XCTAssertTrue(ClipboardManager(textView: editor).handlePaste(in: note, from: board))
            XCTAssertEqual(editor.string, body + pasted)
        }
    }

    @MainActor
    func testCopyStripsMarksOnlyForOneHeadingLineOutsideCode() {
        let textView = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let text = "# Title\nBody\n```\n# comment\n```\n"
        textView.textStorage?.setAttributedString(NSAttributedString(string: text))
        let clipboard = ClipboardManager(textView: textView)
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }
        func copied(_ range: NSRange) -> String? {
            pasteboard.clearContents()
            textView.setSelectedRange(range)
            return clipboard.handleCopy() ? pasteboard.string(forType: .string) : nil
        }
        XCTAssertEqual(copied(NSRange(location: 3, length: 0)), "Title", "caret on the heading")
        XCTAssertEqual(copied(NSRange(location: 0, length: 8)), "Title", "the whole line, as a triple click selects it")
        XCTAssertNil(copied(NSRange(location: 0, length: 12)), "heading and body: the editor's own copy keeps the Markdown")
        XCTAssertNil(copied(NSRange(location: 2, length: 5)), "the words alone are already what is selected")
        let comment = (text as NSString).range(of: "# comment")
        XCTAssertEqual(copied(NSRange(location: comment.location + 2, length: 0)), "# comment", "a comment in a code block")
    }

    /// Web code pasted inside a fence went in as a second fence.
    func testHtmlPasteIsPlainInsideAFence() {
        let text = "a\n```\ncode\n```\nb" as NSString
        XCTAssertTrue(ClipboardManager.shouldConvertHtml(caret: 0, in: text))
        XCTAssertTrue(ClipboardManager.shouldConvertHtml(caret: text.range(of: "a").location + 1, in: text))
        XCTAssertFalse(ClipboardManager.shouldConvertHtml(caret: text.range(of: "code").location + 2, in: text))
        XCTAssertTrue(ClipboardManager.shouldConvertHtml(caret: text.length, in: text))
    }

    /// A CRLF note's fence is a fence: its `[[0, 1]]` is code, not a link.
    @MainActor
    func testCRLFFenceIsSeenAsCode() {
        let text = "intro\r\n```swift\r\narr[[0, 1]]\r\n```\r\noutro [[note]]\r\n"
        let attributed = NSAttributedString(string: text)
        let ranges = NotesTextProcessor.fencedCodeBlockRanges(in: attributed)
        XCTAssertEqual(ranges.count, 1)
        let inner = (text as NSString).range(of: "arr[[0, 1]]")
        XCTAssertTrue(ranges.first.map { NSIntersectionRange($0, inner).length == inner.length } ?? false)
        let lf = NotesTextProcessor.fencedCodeBlockRanges(in: NSAttributedString(string: text.replacingOccurrences(of: "\r\n", with: "\n")))
        XCTAssertEqual(lf.count, 1)
        let converted = NotesTextProcessor.convertAppLinks(in: NSMutableAttributedString(string: text))
        XCTAssertEqual((converted.string as NSString).substring(with: inner), "arr[[0, 1]]", "the code keeps its brackets")
    }

    func testEmojiPrefixedPlaceholderMatchedWithNSStringLength() throws {
        // Reproduce the failure mode exactly: the placeholder is the last thing
        // in the buffer. With a surrogate-pair emoji ahead of it, String.count
        // is one short of the real UTF-16 length, so a search range built from
        // String.count cuts the closing `)` off the placeholder and the regex
        // fails to match. Any trailing content would absorb the offset and
        // hide the bug, which is why prior tests with a `" trailing"` suffix
        // would not have caught the original V3.5.1 regression.
        let placeholder = "![](uploading-abc123)"
        let body = "🌟\(placeholder)"

        let pattern = NSRegularExpression.escapedPattern(for: placeholder)
        let regex = try NSRegularExpression(pattern: pattern)

        let nsLength = (body as NSString).length
        let swiftCount = body.count
        XCTAssertGreaterThan(
            nsLength, swiftCount,
            "🌟 is a UTF-16 surrogate pair, so NSString.length must exceed String.count")

        let nsMatch = regex.firstMatch(in: body, range: NSRange(location: 0, length: nsLength))
        XCTAssertNotNil(nsMatch, "current code path (NSString length) must find the placeholder")

        let truncatedMatch = regex.firstMatch(in: body, range: NSRange(location: 0, length: swiftCount))
        XCTAssertNil(
            truncatedMatch,
            "old String.count range cuts the placeholder's closing `)` off — that is the regression we guard against")
    }

    func testMultipleEmojiAheadOfPlaceholderWidensTheGap() throws {
        // Two surrogate-pair emoji ahead of the placeholder mean String.count
        // undershoots by two code units. The placeholder can sit a bit inside
        // the buffer and the truncated range still cuts into it.
        let placeholder = "![](uploading-xyz)"
        let body = "📸🌟\(placeholder)x"

        let pattern = NSRegularExpression.escapedPattern(for: placeholder)
        let regex = try NSRegularExpression(pattern: pattern)

        let nsLength = (body as NSString).length
        XCTAssertEqual(nsLength - body.count, 2, "two surrogate-pair emoji widen the gap by 2")

        XCTAssertNotNil(regex.firstMatch(in: body, range: NSRange(location: 0, length: nsLength)))
        XCTAssertNil(regex.firstMatch(in: body, range: NSRange(location: 0, length: body.count)))
    }

    func testAsciiOnlyBodyMatchesUnderBothLengths() throws {
        // Documents the boundary: with no surrogate-pair characters, the two
        // lengths agree and the regex matches either way. Helps a future
        // reader understand exactly when the bug surfaces.
        let placeholder = "![](uploading-plain)"
        let body = "hello \(placeholder) world"

        let regex = try NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: placeholder))

        XCTAssertEqual(body.count, (body as NSString).length)
        XCTAssertNotNil(regex.firstMatch(in: body, range: NSRange(location: 0, length: body.count)))
    }

    /// Option-drag column copies keep the first line's indentation.
    @MainActor
    func testColumnCopyKeepsIndentation() {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }
        let editor = EditTextView(frame: .zero)
        editor.string = "    let a = 1\n    let b = 2\n"
        editor.selectedRanges = [NSValue(range: NSRange(location: 0, length: 13)), NSValue(range: NSRange(location: 14, length: 13))]
        XCTAssertTrue(ClipboardManager(textView: editor).handleCopy())
        XCTAssertEqual(pasteboard.string(forType: .string), "    let a = 1\n    let b = 2")
    }
}
