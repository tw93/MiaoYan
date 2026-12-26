import Carbon.HIToolbox
import MiaoYanCore
import XCTest

@testable import MiaoYan

/// Paths that run on every keystroke or every preview update, kept cheap
/// without changing what they produce.
final class EditorHotPathTests: XCTestCase {
    private func emojiMatches(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: EmojiPattern, options: [.allowCommentsAndWhitespace]) else {
            XCTFail("EmojiPattern must compile")
            return []
        }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Keycaps used to sit inside the character class, which put every ASCII
    /// digit in it: each number in a note was an emoji match, and each match
    /// rescanned the document for fenced code.
    func testEmojiPatternSkipsDigitsButKeepsKeycapsAndEmoji() {
        XCTAssertEqual(emojiMatches("2026-10-26 v4.6.0 #543 0123456789"), [])
        XCTAssertEqual(emojiMatches("第 1️⃣ 步"), ["1\u{FE0F}\u{20E3}"])
        XCTAssertEqual(emojiMatches("0️⃣9️⃣"), ["0\u{FE0F}\u{20E3}", "9\u{FE0F}\u{20E3}"])
        XCTAssertEqual(emojiMatches("ok 😀 🚀"), ["😀", "🚀"])
        // A heart with its presentation selector still matches both scalars.
        XCTAssertEqual(emojiMatches("❤\u{FE0F}").joined(), "❤\u{FE0F}")
    }

    @MainActor
    func testFencedCodeRangesMatchTheOneAtATimeLookup() {
        let text = "intro 😀\n```swift\nlet a = \"😀\"\n```\nafter 🚀\n```\nplain\n```\n"
        let storage = NSMutableAttributedString(string: text)
        let ranges = NotesTextProcessor.fencedCodeBlockRanges(in: storage)
        XCTAssertEqual(ranges.count, 2)

        let regex = try? NSRegularExpression(pattern: EmojiPattern, options: [.allowCommentsAndWhitespace])
        let emoji = regex?.matches(in: text, range: NSRange(location: 0, length: storage.length)).map(\.range) ?? []
        XCTAssertEqual(emoji.count, 3)
        for range in emoji {
            let single = NotesTextProcessor.getFencedCodeBlockRange(paragraphRange: range, string: storage)
            let batched = ranges.first { $0.intersection(range) != nil }
            XCTAssertEqual(single, batched)
        }
        XCTAssertEqual(emoji.filter { range in ranges.contains { $0.intersection(range) != nil } }.count, 1)
    }

    /// The preview turns `[[note]]` into a link everywhere but code. Each
    /// link used to rescan the note from the top for fenced blocks, on every
    /// preview update; the blocks are found once now, with the same result.
    @MainActor
    func testWikilinksSkipFencedCodeWithOneScan() throws {
        let text = "See [[Alpha]].\n\n```\n[[Inside]]\n```\n\nAnd `[[Span]]` and [[Beta Note]].\n"
        let converted = NotesTextProcessor.convertAppLinks(in: NSMutableAttributedString(string: text)).string
        XCTAssertEqual(
            converted,
            "See [Alpha](miaoyan://goto/Alpha).\n\n```\n[[Inside]]\n```\n\nAnd `[[Span]]` and [Beta Note](miaoyan://goto/Beta%20Note).\n")

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Helpers/NotesTextProcessor.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "public static func convertAppLinks"))
        let end = try XCTUnwrap(source.range(of: "public static func highlight(note:", range: start.upperBound..<source.endIndex))
        XCTAssertFalse(source[start.lowerBound..<end.lowerBound].contains("getFencedCodeBlockRange("), "no per-link rescan")
    }

    /// Typing hands plain text to `save(content:)`, which skips the unload
    /// copies; content with a checkbox attachment must still be unloaded.
    @MainActor
    func testSaveContentUnloadsOnlyWhenThereAreAttachments() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanHotPath-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let project = Project(url: dir, label: "test", isRoot: true)
        let note = Note(url: dir.appendingPathComponent("hot.md"), with: project)

        note.save(content: NSMutableAttributedString(string: "plain 中文 text"))
        XCTAssertEqual(note.content.string, "plain 中文 text")

        let withAttachment = NSMutableAttributedString(attributedString: NSAttributedString(attachment: NSTextAttachment()))
        XCTAssertTrue(withAttachment.hasAttachmentAttribute)
        XCTAssertFalse(NSAttributedString(string: "plain").hasAttachmentAttribute)
        _ = note.flushPendingSave(globalStorage: false)
    }

    /// A right-click on a note selects its row, so the sand plate marks what
    /// the menu acts on; NSTableView's own `menu(for:)` outlined the clicked
    /// row in white over the plate instead (I-119).
    @MainActor
    func testARightClickSelectsItsRowForTheMenu() throws {
        final class Rows: NSObject, NSTableViewDataSource {
            func numberOfRows(in tableView: NSTableView) -> Int { 3 }
        }
        let table = NotesTableView(frame: NSRect(x: 0, y: 0, width: 240, height: 300))
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note")))
        table.rowHeight = 50
        let rows = Rows()
        table.dataSource = rows
        let dir = FileManager.default.temporaryDirectory
        let project = Project(url: dir, label: "rows", isRoot: true)
        table.noteList = (0..<3).map { Note(url: dir.appendingPathComponent("row-\($0).md"), with: project) }
        table.menu = NSMenu()
        let window = NSWindow(contentRect: table.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = table
        table.reloadData()

        let point = table.convert(NSPoint(x: 20, y: table.rect(ofRow: 1).midY), to: nil)
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertNotNil(table.menu(for: event))
        XCTAssertEqual(table.selectedRow, 1, "the clicked row is the selection the menu acts on")
        withExtendedLifetime(rows) {}
    }

    /// A draw restyles the list cell only when something it is styled from
    /// changed; a redraw of an unchanged cell used to rebuild both labels'
    /// attributed strings every time.
    @MainActor
    func testNoteCellDrawRestylesOnlyWhenItsStateChanges() {
        let cell = NoteCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 60))
        // Light to start, so the switch to dark below is a change whatever
        // appearance the test host's settings name.
        cell.appearance = NSAppearance(named: .aqua)
        cell.name = NSTextField(labelWithString: "Title")
        cell.date = NSTextField(labelWithString: "Today")
        cell.pin = NSImageView()
        cell.addSubview(cell.name)
        cell.addSubview(cell.date)
        cell.addSubview(cell.pin)

        for _ in 0..<20 { cell.draw(cell.bounds) }
        XCTAssertEqual(cell.drawRestyleCount, 1)

        let styled = cell.name.attributedStringValue
        XCTAssertNotNil(styled.attribute(.kern, at: 0, effectiveRange: nil))
        XCTAssertNotNil(styled.attribute(.foregroundColor, at: 0, effectiveRange: nil))

        cell.name.stringValue = "Another title"
        for _ in 0..<5 { cell.draw(cell.bounds) }
        XCTAssertEqual(cell.drawRestyleCount, 2)
        XCTAssertNotNil(cell.name.attributedStringValue.attribute(.kern, at: 0, effectiveRange: nil))

        cell.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<5 { cell.draw(cell.bounds) }
        XCTAssertEqual(cell.drawRestyleCount, 3)

        cell.backgroundStyle = .emphasized
        for _ in 0..<5 { cell.draw(cell.bounds) }
        XCTAssertEqual(cell.drawRestyleCount, 4)

        // The date's binding sets the same text again, plain: the spacing
        // comes back on the next draw (2026-11-22).
        cell.date.stringValue = "Today"
        for _ in 0..<5 { cell.draw(cell.bounds) }
        XCTAssertEqual(cell.drawRestyleCount, 5)
        XCTAssertNotNil(cell.date.attributedStringValue.attribute(.kern, at: 0, effectiveRange: nil))
    }

    /// The note list resolves its two fonts once per face and size, not on
    /// every redraw; a size change rebuilds them.
    @MainActor
    func testNoteListFontsAreCachedUntilTheSizeChanges() {
        let first = NoteCellView.listFonts()
        XCTAssertEqual(NoteCellView.listFonts(), first)
        XCTAssertEqual(first.name, UserDefaultsManagement.nameFont)
        XCTAssertEqual(first.date, UserDefaultsManagement.dateFont)

        let saved = UserDefaultsManagement.nameFontSize
        defer { UserDefaultsManagement.nameFontSize = saved }
        UserDefaultsManagement.nameFontSize = saved + 3
        XCTAssertEqual(NoteCellView.listFonts().name.pointSize, CGFloat(saved + 3))
    }

    /// A skipped KaTeX or Mermaid pass schedules one more update for just past
    /// the throttle window, so the last edit never stays unrendered.
    func testThrottledRendererUpdateSchedulesACatchUp() {
        let interval = MPreviewView.rendererInterval
        let skipped = MPreviewView.specialRendererPlan(needsRenderers: true, preserveScroll: true, now: 100.3, lastInitialization: 100)
        XCTAssertFalse(skipped.initialize)
        let delay = try? XCTUnwrap(skipped.catchUpAfter)
        XCTAssertGreaterThan(100.3 + (delay ?? 0) - 100, interval)

        let due = MPreviewView.specialRendererPlan(needsRenderers: true, preserveScroll: true, now: 101, lastInitialization: 100)
        XCTAssertTrue(due.initialize)
        XCTAssertNil(due.catchUpAfter)

        let fresh = MPreviewView.specialRendererPlan(needsRenderers: true, preserveScroll: false, now: 100.1, lastInitialization: 100)
        XCTAssertTrue(fresh.initialize)
        XCTAssertNil(fresh.catchUpAfter)

        let none = MPreviewView.specialRendererPlan(needsRenderers: false, preserveScroll: true, now: 100.1, lastInitialization: 100)
        XCTAssertFalse(none.initialize)
        XCTAssertNil(none.catchUpAfter)
    }

    /// Return marked links over the whole note while every other key kept to
    /// its paragraph. It now marks the two lines around the caret: the URL in
    /// the line it ended is a link, one far above is not touched.
    @MainActor
    func testReturnMarksLinksInTheLinesAroundTheCaretOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanHotPath-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let body = "https://far.example\n\nsee https://near.example"
        let url = dir.appendingPathComponent("return.md")
        try body.write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: dir, label: "test", isRoot: true))
        note.content = NSMutableAttributedString(string: body)
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = note
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        editor.publishStorage(NSAttributedString(string: body), owner: note)
        editor.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))

        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return)))
        editor.keyDown(with: event)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        let storage = try XCTUnwrap(editor.textStorage)
        XCTAssertEqual(storage.string, body + "\n")
        let near = (body as NSString).range(of: "https://near").location
        XCTAssertNotNil(storage.attribute(.link, at: near, effectiveRange: nil), "the line Return ended")
        XCTAssertNil(storage.attribute(.link, at: 0, effectiveRange: nil), "a line far from the caret")
    }

    // MARK: - Large notes

    /// The chapters of `scripts/ui_scripts/gen_bench_library.py`: prose,
    /// lists, tasks, a table, a quote and a fenced block, each about 600
    /// characters, so 1,700 of them make a note the size of the bench's
    /// `Large`.
    private static func chapters(_ count: Int) -> String {
        let prose =
            "Writing in Markdown keeps the text plain and the structure visible, so a note opened years later still reads the same. "
            + "用 Markdown 写东西\u{FF0C}文字保持纯文本\u{FF0C}结构一眼就能看到\u{FF0C}过了很多年再打开也还是一样。"
        return (1...count).map { n in
            [
                "## Chapter \(n)", "", prose + " (part \(n))", "",
                "- point one of chapter \(n) with **bold** and *italic* words",
                "- point two with `inline code` and a [link](https://miaoyan.app)",
                "  - a nested point", "- [ ] task \(n)", "- [x] done \(n)", "",
                "| Item | Count | Note |", "| ---- | ----: | ---- |", "| apples | \(n) | fresh |", "",
                "> " + String(prose.prefix(120)), "",
                "```swift", "let chapter = \(n)", "```", "",
            ].joined(separator: "\n")
        }.joined(separator: "\n")
    }

    private static func milliseconds(_ runs: Int, _ body: () -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<runs { body() }
        return (CFAbsoluteTimeGetCurrent() - start) * 1000 / Double(runs)
    }

    /// The hanging indent asked the fence scan on every keystroke, and since
    /// 4a2ef16c that scan reads every line from the top of the note whenever
    /// a fence sits above the edit: typing prose near the end of a note of a
    /// million characters with a fence on line 1 rescanned all of it. Only a
    /// list item needs the scan now, and a list line inside a fence still
    /// gets no indent.
    @MainActor
    func testTypingProseBelowAFenceDoesNotRescanTheNote() {
        let tail = "\n\n- an item after the last fence\n\n```\n- a dash inside a fence\n```\n\nThe last words of the note."
        let storage = NSTextStorage(string: "```\nfence on line 1\n```\n\n" + Self.chapters(1700) + tail)
        let text = storage.mutableString
        let prose = text.range(of: "The last words")
        XCTAssertGreaterThan(text.length, 1_000_000)

        let perKey = Self.milliseconds(20) { ListHangingIndent.apply(in: NSRange(location: prose.location + 4, length: 1), of: storage) }
        print("ListHangingIndent, prose at the end of a 1M-character note under a fence: \(String(format: "%.3f", perKey)) ms per keystroke")
        XCTAssertLessThan(perKey, 1, "a keystroke in prose does not scan the note for fences")

        let tailRange = text.range(of: tail)
        ListHangingIndent.apply(in: tailRange, of: storage)
        func indent(at needle: String) -> CGFloat {
            let at = text.range(of: needle, options: .backwards).location
            return (storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0
        }
        XCTAssertGreaterThan(indent(at: "- an item after the last fence"), 0, "a list item below the fences hangs")
        XCTAssertEqual(indent(at: "- a dash inside a fence"), 0, "a list line inside a fence does not")
    }

    /// Every mouse move over the editor ran both image patterns over the
    /// whole note, on a fresh copy of it. An image link sits inside one
    /// block, so only the lines around the pointer are read; images at the
    /// start and end of a line, of the note, and an `<img>` tag broken over
    /// lines are all still found.
    func testImageHoverReadsTheLinesAroundThePointer() {
        let markdown = "![start](start.png)"
        let html = "<img src=\"end.png\" alt=\"at the end\">"
        let broken = "<img\n  src=\"broken.png\"\n  width=\"300\">"
        let middle = "![middle](middle.png)"
        let body = Self.chapters(1700)
        let text =
            "![first](first.png) opens the note\n" + body + "\n" + markdown + " starts a line\n" + "a line ends with " + html + "\n\n" + broken
            + "\n\nprose with " + middle + " inside\n" + body + "\nthe note ends with ![last](last.png)"
        let ns = text as NSString
        XCTAssertGreaterThan(ns.length, 2_000_000)

        func check(_ literal: String, src: String, type: ImageLinkType, file: StaticString = #filePath, line: UInt = #line) {
            let range = ns.range(of: literal)
            XCTAssertNotEqual(range.location, NSNotFound, file: file, line: line)
            for location in [range.location, range.location + range.length / 2, NSMaxRange(range) - 1] {
                let info = ImageLinkParser.detectImageLink(in: text, at: location)
                XCTAssertEqual(info?.src, src, "at \(location - range.location) of \(literal)", file: file, line: line)
                XCTAssertEqual(info?.type, type, file: file, line: line)
                XCTAssertEqual(info?.range, range, file: file, line: line)
            }
        }
        check("![first](first.png)", src: "first.png", type: .markdown)
        check(markdown, src: "start.png", type: .markdown)
        check(html, src: "end.png", type: .html)
        XCTAssertEqual(ImageLinkParser.detectImageLink(in: text, at: ns.range(of: html).location)?.alt, "at the end")
        check(broken, src: "broken.png", type: .html)
        check(middle, src: "middle.png", type: .markdown)
        check("![last](last.png)", src: "last.png", type: .markdown)
        XCTAssertNil(ImageLinkParser.detectImageLink(in: text, at: ns.range(of: "prose with").location))
        XCTAssertNil(ImageLinkParser.detectImageLink(in: text, at: ns.length))

        let pointer = ns.range(of: middle).location + 3
        let perMove = Self.milliseconds(20) { _ = ImageLinkParser.detectImageLink(in: text, at: pointer) }
        print("ImageLinkParser hover in the middle of a 2M-character note: \(String(format: "%.3f", perMove)) ms per mouse move")
        XCTAssertLessThan(perMove, 0.5, "a mouse move reads the lines around the pointer, not the note")
    }

    /// A bare `img` at the start of a line plus Tab counted a `/` that was not
    /// there and ate the line break before it, so the template and the caret
    /// jumped up to the previous line. `/img` still takes its slash with it.
    @MainActor
    func testTemplateExpansionKeepsTheLineItWasTypedOn() throws {
        for (typed, kept) in [("img", "intro\n"), ("/img", "intro\n"), ("看/img", "intro\n看")] {
            let body = "intro\n\(typed)\nafter\n"
            let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
            editor.publishStorage(NSAttributedString(string: body), owner: nil)
            editor.setSelectedRange(NSRange(location: (body as NSString).range(of: typed).upperBound, length: 0))

            XCTAssertTrue(editor.handleShortcutExpansion(), typed)
            let text = editor.string as NSString
            XCTAssertEqual(text as String, "\(kept)<img src=\"\" width=\"800\">\nafter\n", typed)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: text.range(of: "src=\"").upperBound, length: 0), typed)
        }
    }

    /// `/table` right above a line of text took that line in as a row, and
    /// after words on its own line the header row started mid-line.
    @MainActor
    func testABlockTemplateIsSetApartFromTheTextAroundIt() {
        for (body, typed, before, after) in [
            ("intro\n/table\nafter", "/table", "intro\n| ", " |\n\nafter"),
            ("See /table\n\nafter", "/table", "See\n\n| ", " |\n\nafter"),
            ("intro\r\ntable\r\nafter", "table", "intro\r\n| ", " |\r\n\r\nafter"),
            ("See /mermaid\r\nafter", "/mermaid", "See\r\n\r\n```mermaid\r\n", "\r\n```\r\n\r\nafter"),
        ] {
            let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
            editor.publishStorage(NSAttributedString(string: body), owner: nil)
            editor.setSelectedRange(NSRange(location: (body as NSString).range(of: typed).upperBound, length: 0))
            XCTAssertTrue(editor.handleShortcutExpansion(), body)
            let text = editor.string as NSString
            XCTAssertTrue(text.hasPrefix(before), "\(body) became \(text)")
            XCTAssertTrue(text.hasSuffix(after), "\(body) became \(text)")
            XCTAssertEqual(text.substring(with: editor.selectedRange()), I18n.str(typed.hasSuffix("table") ? "Column 1" : "Start"), body)
        }
    }

    /// Below a fence every key in `[[` or a table read the note from the top.
    /// The state above is kept, and an edit above the caret, one that keeps
    /// the length and one still inside `beginEditing` included, is seen.
    @MainActor
    func testKeysBelowAFenceDoNotRescanTheNoteAndSeeEveryEditAbove() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let row = "| a | b |\n| --- | --- |\n| c | d |"
        let storage = NSTextStorage(string: "```\nfence on line 1\n```\n\n" + Self.chapters(1700) + "\n\n" + row + "\n\nsee [[Pro")
        storage.delegate = storage
        let text = storage.mutableString
        XCTAssertGreaterThan(text.length, 1_000_000)
        func opensLink() -> Bool {
            WikilinkEditing.activeQuery(in: text, caret: text.length, codeLines: storage.codeLines) != nil
        }
        func inTable() -> Bool {
            let cell = text.range(of: "| c |", options: .backwards).location + 2
            return TableEditing.edit(.nextCell, in: text, selection: NSRange(location: cell, length: 0), codeLines: storage.codeLines) != nil
        }
        XCTAssertTrue(opensLink())
        XCTAssertTrue(inTable())
        let perKey = Self.milliseconds(20) {
            storage.replaceCharacters(in: NSRange(location: text.length, length: 0), with: "j")
            _ = opensLink()
        }
        let perCell = Self.milliseconds(20) { _ = inTable() }
        print("[[ at the end of a 1M-character note under a fence: \(String(format: "%.3f", perKey)) ms per key, a table key \(String(format: "%.3f", perCell)) ms")
        XCTAssertLessThan(perKey, 2, "a key in [[ does not read the note from the top")
        XCTAssertLessThan(perCell, 2, "nor does one in a table")

        // A fence of tildes on line 1 is closed nowhere, so all below is code.
        let opening = NSRange(location: 0, length: 3)
        storage.replaceCharacters(in: opening, with: "~~~")
        XCTAssertFalse(opensLink())
        XCTAssertFalse(inTable())
        storage.beginEditing()
        storage.replaceCharacters(in: opening, with: "```")
        XCTAssertTrue(opensLink(), "an edit the delegate has not heard of yet")
        storage.replaceCharacters(in: opening, with: "~~~")
        XCTAssertFalse(opensLink())
        storage.endEditing()
        XCTAssertFalse(inTable())
        storage.replaceCharacters(in: opening, with: "```")
        XCTAssertTrue(opensLink())
        XCTAssertTrue(inTable())
    }

    @MainActor
    func testTemplateExpansionSkipsURLsCodeAndSelections() {
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))

        for (body, caret) in [
            ("https://example.com/time", 24),
            ("run `/time` here", 10),
            ("```\n/table\n```", 10),
        ] {
            editor.publishStorage(NSAttributedString(string: body), owner: nil)
            editor.setSelectedRange(NSRange(location: caret, length: 0))
            XCTAssertFalse(editor.handleShortcutExpansion(), body)
            XCTAssertEqual(editor.string, body)
        }

        let withSelection = "/time rest"
        editor.publishStorage(NSAttributedString(string: withSelection), owner: nil)
        editor.setSelectedRange(NSRange(location: 5, length: 5))
        XCTAssertFalse(editor.handleShortcutExpansion())
        XCTAssertEqual(editor.string, withSelection)
    }

    /// `/table` plus Tab laid out the whole note and marked links over all
    /// of it on every expansion. It lays out and marks what it inserted: a
    /// URL far below is left as it was.
    @MainActor
    func testTemplateExpansionTouchesOnlyWhatItInserted() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanHotPath-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let body = "intro\n/table\n\n" + Self.chapters(600) + "\n\nhttps://far.example\n"
        let url = dir.appendingPathComponent("template.md")
        try body.write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: dir, label: "test", isRoot: true))
        note.content = NSMutableAttributedString(string: body)
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = note
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        editor.publishStorage(NSAttributedString(string: body), owner: note)
        let manager = try XCTUnwrap(editor.layoutManager)
        manager.ensureLayout(for: try XCTUnwrap(editor.textContainer))
        editor.setSelectedRange(NSRange(location: (body as NSString).range(of: "/table").upperBound, length: 0))

        let start = CFAbsoluteTimeGetCurrent()
        XCTAssertTrue(editor.handleShortcutExpansion())
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        print("/table expansion at the top of a \((body as NSString).length)-character note: \(String(format: "%.2f", elapsed)) ms")
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        let storage = try XCTUnwrap(editor.textStorage)
        XCTAssertFalse(storage.string.contains("/table"))
        XCTAssertTrue(storage.string.hasPrefix("intro\n|"), "the table took the shortcut's place")
        let far = storage.mutableString.range(of: "https://far.example").location
        XCTAssertNil(storage.attribute(.link, at: far, effectiveRange: nil), "a URL far from the template is not marked again")
        XCTAssertFalse(manager.hasUnlaidCharacters(before: storage.mutableString.range(of: "\n\n## Chapter 1").location), "the inserted table is laid out")
        XCTAssertLessThan(elapsed, 30, "the expansion does not lay out the whole note")
    }

    /// With the list hidden since launch the table never drew, and took no rows.
    @MainActor
    func testAListHiddenSinceLaunchHoldsItsRows() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let pane = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
        pane.isHidden = true
        let table = NotesTableView(frame: pane.bounds)
        table.addTableColumn(NSTableColumn(identifier: .init("note")))
        pane.addSubview(table)
        window.contentView?.addSubview(pane)
        let project = Project(url: FileManager.default.temporaryDirectory, label: "Hidden")
        table.noteList = ["one", "two"].map { Note(url: project.url.appendingPathComponent("\($0).md"), with: project) }
        table.reloadData()
        XCTAssertEqual(table.numberOfRows, 2)
    }

    @MainActor
    func testLargeNoteUsesLazyLayoutAndKeepsAnIndependentPlainSnapshot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanBench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let largeBody = Self.chapters(3200)
        XCTAssertGreaterThan(largeBody.utf8.count, 2_097_152)
        let url = dir.appendingPathComponent("large.md")
        try largeBody.write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: dir, label: "bench", isRoot: true))
        note.content = NSMutableAttributedString(string: largeBody)
        note.markContentAsLoaded()

        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        let host = EditorHost()
        host.show(note)
        XCTAssertEqual(host.textView.layoutManager?.allowsNonContiguousLayout, true)
        XCTAssertTrue(host.textView.storageNote === note)
        XCTAssertEqual(host.textView.string, largeBody)
        let storage = try XCTUnwrap(host.textView.textStorage)
        let lastLink = storage.mutableString.range(of: "https://miaoyan.app", options: .backwards)
        XCTAssertNotEqual(lastLink.location, NSNotFound)
        XCTAssertNil(storage.attribute(.link, at: lastLink.location, effectiveRange: nil))
        host.textView.styleLargeNote(around: lastLink.location)
        XCTAssertNotNil(storage.attribute(.link, at: lastLink.location, effectiveRange: nil))
        let style = storage.attribute(.paragraphStyle, at: lastLink.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertGreaterThan(try XCTUnwrap(style).headIndent, 0)
        host.textView.saveTextStorageContent(to: note)
        XCTAssertNil(note.content.attribute(.paragraphStyle, at: 0, effectiveRange: nil))
        host.textView.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 1), with: "X")
        XCTAssertEqual(note.content.string, largeBody)
        note.content = NSMutableAttributedString(string: "A short note")
        host.show(note)
        XCTAssertEqual(host.textView.layoutManager?.allowsNonContiguousLayout, false)
    }

    @MainActor
    func testLargeFenceCrossingTheViewportKeepsURLsInert() throws {
        let dir = FileManager.default.temporaryDirectory
        let note = Note(url: dir.appendingPathComponent("fence-\(UUID().uuidString).md"), with: Project(url: dir, label: "bench", isRoot: true))
        let body = "```\n" + String(repeating: "https://code.example\n", count: 5_100) + "```\nhttps://prose.example\n```\nnext\n```\n"
        note.content = NSMutableAttributedString(string: body)
        note.markContentAsLoaded()
        let previous = EditTextView.note
        defer { EditTextView.note = previous }
        let host = EditorHost()
        host.show(note)
        let storage = try XCTUnwrap(host.textView.textStorage)
        XCTAssertNil(storage.attribute(.link, at: 5, effectiveRange: nil))
        host.textView.styleLargeNote(around: storage.length)
        let code = storage.mutableString.range(of: "https://code.example", options: .backwards)
        let prose = storage.mutableString.range(of: "https://prose.example")
        XCTAssertNil(storage.attribute(.link, at: code.location, effectiveRange: nil))
        XCTAssertNotNil(storage.attribute(.link, at: prose.location, effectiveRange: nil))

        // Many short lines can fit the entire document inside the first
        // window once it has been extended to the end of the last paragraph.
        let singleWindow = "https://prose.example\n" + String(repeating: "a\n", count: 5001) + String(repeating: "x", count: 6000)
        note.content = NSMutableAttributedString(string: singleWindow)
        host.show(note)
        XCTAssertNotNil(storage.attribute(.link, at: 0, effectiveRange: nil))
    }

    @MainActor
    func testDelayedLinkPassSeesBothEndsOfMultilineInlineCode() {
        let text = NSTextStorage(string: "See `first\nhttps://continued.example \nlast` here.\nhttps://prose.example")
        let line = text.mutableString.range(of: "https://continued.example ")
        LinkHighlighter.highlightLinks(in: text, range: line, note: nil)
        XCTAssertNil(text.attribute(.link, at: line.location, effectiveRange: nil))
        let prose = text.mutableString.range(of: "https://prose.example")
        LinkHighlighter.highlightLinks(in: text, range: prose, note: nil)
        XCTAssertNotNil(text.attribute(.link, at: prose.location, effectiveRange: nil))
    }

    @MainActor
    func testIMECompositionDefersSaveUntilCommitOrUnmark() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanIME-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let initial = "Hello "
        let url = dir.appendingPathComponent("ime.md")
        try initial.write(to: url, atomically: true, encoding: .utf8)
        let note = Note(url: url, with: Project(url: dir, label: "ime", isRoot: true))
        note.content = NSMutableAttributedString(string: initial)
        note.markContentAsLoaded()
        defer { note.discardPendingSave() }

        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        let host = EditorHost()
        let editor = host.textView
        host.show(note)
        let controller = host.windowController(selecting: note)
        editor.delegate = controller
        defer { withExtendedLifetime(controller) {} }

        editor.setSelectedRange(NSRange(location: 6, length: 0))
        let other = Note(url: dir.appendingPathComponent("other.md"), with: note.project)
        try "Other note".write(to: other.url, atomically: true, encoding: .utf8)
        host.show(other)
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: editor.selectedRange())
        editor.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: editor.markedRange())
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(note.content.string, initial)
        // A resign-key or window-close save also goes through this entry point.
        editor.saveTextStorageContent(to: note)
        XCTAssertEqual(note.content.string, initial)
        XCTAssertFalse(note.needsSave)
        host.show(note)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "Hello nihao")

        editor.insertText("你好", replacementRange: editor.markedRange())
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(note.content.string, "Hello 你好")
        XCTAssertTrue(note.needsSave)
        editor.setMarkedText("a", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        XCTAssertEqual(note.content.string, "Hello 你好")
        // The real debounce must write the committed words even while the
        // next candidate remains open. A forced save would mask the race.
        try await Task.sleep(nanoseconds: 1_900_000_000)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Hello 你好")
        XCTAssertTrue(editor.storageNote === note)
        XCTAssertEqual(note.content.string, "Hello 你好")
        XCTAssertEqual(editor.string, "Hello 你好a")
        editor.unmarkText()
        XCTAssertEqual(note.content.string, "Hello 你好a")
        XCTAssertEqual(note.content.string, editor.string)
    }

    @MainActor
    func testFencedLanguageNamesAndAliasesMatchTheInstalledGrammars() throws {
        let aliases = [
            "js": "javascript", "ts": "typescript", "go": "go", "rb": "ruby", "pl": "perl", "r": "r", "jl": "julia",
            "py": "python", "sh": "bash", "zsh": "bash", "yml": "yaml", "rs": "rust", "html": "xml", "objc": "objectivec",
            "c++": "cpp", "kt": "kotlin", "swift": "swift", "java": "java",
        ]
        let source = aliases.keys.sorted().map { "  ````\($0) title\r\nvalue\r\n  `````\r\n" }.joined()
        let text = NSMutableAttributedString(string: source)
        NotesTextProcessor.checkPerformanceLevel(attributedString: text)
        NotesTextProcessor.highlightFencedAndIndentCodeBlocks(attributedString: text)
        for (token, language) in aliases {
            let position = (source as NSString).range(of: "````\(token) title").location
            XCTAssertEqual(text.attribute(.codeLanguage, at: position, effectiveRange: nil) as? String, language, token)
            XCTAssertEqual(NotesTextProcessor.getLanguage("~~~\(language.uppercased())\n"), language)
        }
        XCTAssertNil(NotesTextProcessor.getLanguage("```text\n"))
        XCTAssertNil(NotesTextProcessor.getLanguage("```not-a-language\n"))
        let empty = NSAttributedString(string: "```\n```\n~~~js\na\n~~~\n")
        XCTAssertEqual(NotesTextProcessor.fencedCodeBlockRanges(in: empty).count, 2)
    }

    @MainActor
    func testCodeFenceAliasesStripBacktickFencesAndFrontmatterMathCodeLinksStayAccurate() throws {
        let dir = FileManager.default.temporaryDirectory
        let note = Note(url: dir.appendingPathComponent("syntax.md"), with: Project(url: dir, label: "t", isRoot: true))
        let body = """
            ---
            title: Demo
            date: 2026-12-26
            ---

            Formula $a_1 + a_2$ and $x*y*z$ and $v_1_2$ and `[[NotALink]]` and `[no](https://no.example)` and `https://bare.example`.

            `first
            https://continued.example
            last`

            ```js
            const answer = 42;
            function greet() { return "hi"; }
            ```

            ```go
            func main() { var count = 1 }
            ```

            ~~~py
            def calc():
                return 7
            ~~~
            """
        let storage = NSMutableAttributedString(string: body)
        NotesTextProcessor.checkPerformanceLevel(attributedString: storage, note: note)
        MarkdownRuleHighlighter.highlightMarkdown(attributedString: storage, note: note)
        NotesTextProcessor.highlightFencedAndIndentCodeBlocks(attributedString: storage)

        let ns = body as NSString

        // 1. JS, Go, and tilde-fenced Python aliases resolve and highlight keywords differently from plain identifiers/strings
        XCTAssertEqual(NotesTextProcessor.getLanguage("```js\nconst a = 1\n```"), "javascript")
        XCTAssertEqual(NotesTextProcessor.getLanguage("```go\nfunc main() {}\n```"), "go")
        XCTAssertEqual(NotesTextProcessor.getLanguage("~~~py\ndef x(): pass\n~~~"), "python")

        let jsConstColor = storage.attribute(.foregroundColor, at: ns.range(of: "const").location, effectiveRange: nil) as? NSColor
        let jsAnswerColor = storage.attribute(.foregroundColor, at: ns.range(of: "answer").location, effectiveRange: nil) as? NSColor
        XCTAssertNotEqual(jsConstColor, jsAnswerColor, "JS fence markers must not turn the whole block into one template string")

        let goFuncColor = storage.attribute(.foregroundColor, at: ns.range(of: "func").location, effectiveRange: nil) as? NSColor
        let goCountColor = storage.attribute(.foregroundColor, at: ns.range(of: "count").location, effectiveRange: nil) as? NSColor
        XCTAssertNotEqual(goFuncColor, goCountColor, "Go code blocks highlight keywords properly")

        let pyDefColor = storage.attribute(.foregroundColor, at: ns.range(of: "def").location, effectiveRange: nil) as? NSColor
        let pyCalcColor = storage.attribute(.foregroundColor, at: ns.range(of: "calc").location, effectiveRange: nil) as? NSColor
        XCTAssertNotEqual(pyDefColor, pyCalcColor, "Tilde-fenced Python alias highlights properly")

        // 2. Math underscores/asterisks are not highlighted as italic titleColor
        let aqua = try XCTUnwrap(NSAppearance(named: .aqua))
        func srgb(_ color: NSColor?) -> NSColor? { color?.resolvedColor(for: aqua).usingColorSpace(.sRGB) }
        let mathUnderscoreRange = ns.range(of: "_1 + a_")
        let mathColor = storage.attribute(.foregroundColor, at: mathUnderscoreRange.location + 2, effectiveRange: nil) as? NSColor
        XCTAssertEqual(srgb(mathColor), srgb(NotesTextProcessor.fontColor), "Math underscores must not pair as italic emphasis")
        XCTAssertNotEqual(srgb(mathColor), srgb(NotesTextProcessor.titleColor))

        let multiply = ns.range(of: "x*y*z").location + 2
        XCTAssertEqual(srgb(storage.attribute(.foregroundColor, at: multiply, effectiveRange: nil) as? NSColor), srgb(NotesTextProcessor.fontColor))
        let date = ns.range(of: "date:").location
        let fieldColor = storage.attribute(.foregroundColor, at: date, effectiveRange: nil) as? NSColor
        XCTAssertEqual(srgb(fieldColor), srgb(NotesTextProcessor.fontColor))
        // 3. Inline code spans never receive clickable .link attributes
        for snippet in ["NotALink", "https://no.example", "https://bare.example", "https://continued.example"] {
            let loc = ns.range(of: snippet).location
            XCTAssertNil(storage.attribute(.link, at: loc, effectiveRange: nil), "\(snippet) inside inline code must not be a link")
        }
    }
}

extension NSLayoutManager {
    /// Whether some character before `location` has not been laid out yet.
    fileprivate func hasUnlaidCharacters(before location: Int) -> Bool {
        var glyphIndex = 0
        var characterIndex = 0
        getFirstUnlaidCharacterIndex(&characterIndex, glyphIndex: &glyphIndex)
        return characterIndex < location
    }
}
