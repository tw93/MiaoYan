import Carbon.HIToolbox
import XCTest

@testable import MiaoYan

/// Regression coverage for #543 "文件内容被错误替换": in preview-family modes
/// `EditTextView.note` follows the list selection while `textStorage` keeps the
/// previously edited note's bytes (fill() returns before the editor branch).
/// Whole-buffer persists that trusted `EditTextView.note` then wrote note X's
/// full text into note Y's file. `saveTextStorageContent` must refuse any save
/// whose target is not the storage owner recorded by `publishStorage`.
final class EditorStorageOwnershipTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MiaoYanOwnershipTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    @MainActor
    private func makeNote(_ name: String, body: String) -> Note {
        let url = tempDir.appendingPathComponent(name)
        try? body.write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.content = NSMutableAttributedString(string: body)
        return note
    }

    @MainActor
    func testHTMLTagKeepsTheTextFontAndIsNotACodeBlock() {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "codeFont")
        defaults.set("Menlo", forKey: "codeFont")
        NotesTextProcessor.refreshFonts()
        defer {
            defaults.set(original, forKey: "codeFont")
            NotesTextProcessor.refreshFonts()
        }

        let body = "before <img src=\"a.png\" width=\"300\"> after"
        let note = makeNote("html.md", body: body)
        let storage = NSMutableAttributedString(string: body)
        MarkdownRuleHighlighter.highlightMarkdown(attributedString: storage, note: note)

        let tag = (body as NSString).range(of: "<img")
        XCTAssertNil(storage.attribute(.codeBlock, at: tag.location, effectiveRange: nil))
        let font = storage.attribute(.font, at: tag.location, effectiveRange: nil) as? NSFont
        XCTAssertNotEqual(font?.familyName, "Menlo")
    }

    /// Every tag takes the text face and the markup colour, nested ones too
    /// (`<source>` inside `<video>` went unstyled); an autolink is not a tag.
    @MainActor
    func testEveryHTMLTagTakesTheTextFaceAndCodeColour() throws {
        let body = "Text <video width=\"800\"><source src=\"v.mp4\"></video> and <https://mole.fit/zh>"
        let note = makeNote("tags.md", body: body)
        let storage = NSMutableAttributedString(string: body)
        MarkdownRuleHighlighter.highlightMarkdown(attributedString: storage, note: note)

        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        func resolved(_ color: Any?) -> NSColor? {
            (color as? NSColor)?.resolvedColor(for: light).usingColorSpace(.sRGB)
        }
        let markup = try XCTUnwrap(resolved(NotesTextProcessor.codeColor))
        let text = body as NSString
        for tag in ["<video", "<source", "</video>"] {
            let at = text.range(of: tag).location
            let font = storage.attribute(.font, at: at, effectiveRange: nil) as? NSFont
            XCTAssertEqual(font?.fontName, NotesTextProcessor.font.fontName, tag)
            XCTAssertEqual(font?.pointSize, NotesTextProcessor.font.pointSize, tag)
            let colour = try XCTUnwrap(resolved(storage.attribute(.foregroundColor, at: at, effectiveRange: nil)), tag)
            XCTAssertEqual(colour.redComponent, markup.redComponent, accuracy: 0.01, tag)
            XCTAssertEqual(colour.greenComponent, markup.greenComponent, accuracy: 0.01, tag)
        }
        let link = text.range(of: "mole.fit").location
        let linkFont = storage.attribute(.font, at: link, effectiveRange: nil) as? NSFont
        XCTAssertEqual(linkFont?.fontName, NotesTextProcessor.font.fontName)
        let linkColour = resolved(storage.attribute(.foregroundColor, at: link, effectiveRange: nil))
        XCTAssertFalse(linkColour.map { abs($0.redComponent - markup.redComponent) < 0.01 && abs($0.greenComponent - markup.greenComponent) < 0.01 } ?? false)
    }

    /// Whether each probe took a colour other than the body text's.
    @MainActor
    private func emphasised(_ probes: [String], in body: String) throws -> [String: Bool] {
        let note = makeNote("emphasis-\(UUID().uuidString).md", body: body)
        let storage = NSMutableAttributedString(string: body)
        MarkdownRuleHighlighter.highlightMarkdown(attributedString: storage, note: note)

        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let plain = try XCTUnwrap(NotesTextProcessor.fontColor.resolvedColor(for: light).usingColorSpace(.sRGB))
        var result: [String: Bool] = [:]
        for probe in probes {
            let at = (body as NSString).range(of: probe).location
            XCTAssertNotEqual(at, NSNotFound, probe)
            let colour = try XCTUnwrap(
                (storage.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor)?
                    .resolvedColor(for: light).usingColorSpace(.sRGB), probe)
            result[probe] =
                abs(colour.redComponent - plain.redComponent) > 0.01
                || abs(colour.greenComponent - plain.greenComponent) > 0.01
                || abs(colour.blueComponent - plain.blueComponent) > 0.01
        }
        return result
    }

    /// A `_`, `*` or `~~` in one code span paired with one in the next, and
    /// the prose between the two took the markup colour (#101).
    @MainActor
    func testEmphasisMarksInsideInlineCodeDoNotStyleTheProseBetween() throws {
        for body in [
            "Set `sleeping_tabs` between and `vm_stat` after",
            "Read `_id` between and `_name` after",
            "Match `*.md` between and `*.txt` after",
            "Pass `**kwargs` between and `**options` after",
            "Open `~~/a` between and `~~/b` after",
        ] {
            XCTAssertEqual(try emphasised(["between"], in: body)["between"], false, body)
        }
    }

    /// The `_sign_` of `code_sign_clone` took the italic colour, which the
    /// preview never did (#301); `*` inside a word still marks italic.
    @MainActor
    func testUnderscoresInsideWordsAreNotItalic() throws {
        XCTAssertEqual(try emphasised(["sign"], in: "Edge left code_sign_clone behind")["sign"], false)
        XCTAssertEqual(try emphasised(["and"], in: "Rename foo_bar and baz_qux today")["and"], false)
        XCTAssertEqual(try emphasised(["紧贴"], in: "中文_紧贴_中文")["紧贴"], false)

        XCTAssertEqual(try emphasised(["紧贴"], in: "中文*紧贴*中文")["紧贴"], true)
        XCTAssertEqual(try emphasised(["name"], in: "an _name_with_parts_ here")["name"], true)
    }

    /// `__` inside a word took the bold colour, which the preview never
    /// shows as bold; `**` inside a word and `__` around one still do.
    @MainActor
    func testDoubleUnderscoresInsideWordsAreNotBold() throws {
        XCTAssertEqual(try emphasised(["case"], in: "Call snake__case__name here")["case"], false)
        XCTAssertEqual(try emphasised(["case"], in: "Call snake**case**name here")["case"], true)
        XCTAssertEqual(try emphasised(["strong"], in: "A __strong__ word")["strong"], true)
    }

    /// Real emphasis still highlights, next to code and around it.
    @MainActor
    func testEmphasisOutsideInlineCodeStillHighlights() throws {
        let result = try emphasised(
            ["star", "under", "strong", "struck", "tail", "plain"],
            in: "plain *star* and _under_ and **strong** and ~~struck~~ with `a_b` then *around `x*y` tail*")
        XCTAssertEqual(result["star"], true)
        XCTAssertEqual(result["under"], true)
        XCTAssertEqual(result["strong"], true)
        XCTAssertEqual(result["struck"], true)
        XCTAssertEqual(result["tail"], true)
        XCTAssertEqual(result["plain"], false)
    }

    /// V4.6.0 drew every code-block run outside keywords and comments in the
    /// HTML tags' softened gold, and the blocks read yellow; code went back to
    /// Highlightr's own colours. No code-block run may take that gold, in
    /// either theme, and a plain command keeps Highlightr's text colour.
    @MainActor
    func testCodeBlockKeepsHighlightrColoursNotTheTagGold() throws {
        let body = "```swift\n// load\nlet name = \"MiaoYan\"\n```\n\n```bash\nbrew install --cask miaoyan\n```\n"
        let previous = AppEnvironment.current.userData.isDark
        defer {
            AppEnvironment.current.userData.isDark = previous
            NotesTextProcessor.hl = nil
        }
        for dark in [false, true] {
            AppEnvironment.current.userData.isDark = dark
            NotesTextProcessor.hl = nil
            let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
            func hex(_ color: Any?) -> Int? {
                guard let c = (color as? NSColor)?.resolvedColor(for: appearance).usingColorSpace(.sRGB) else { return nil }
                return Int(round(c.redComponent * 255)) << 16 | Int(round(c.greenComponent * 255)) << 8 | Int(round(c.blueComponent * 255))
            }
            let storage = NSMutableAttributedString(string: body)
            NotesTextProcessor.highlightFencedAndIndentCodeBlocks(attributedString: storage)

            let gold = try XCTUnwrap(hex(NotesTextProcessor.codeColor))
            let text = body as NSString
            var checked = 0
            storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                guard storage.attribute(.codeBlock, at: range.location, effectiveRange: nil) != nil else { return }
                checked += 1
                XCTAssertNotEqual(hex(value), gold, "\(text.substring(with: range)) dark: \(dark)")
            }
            XCTAssertGreaterThan(checked, 2, "dark: \(dark)")
            let brew = hex(storage.attribute(.foregroundColor, at: text.range(of: "brew").location, effectiveRange: nil))
            let keyword = hex(storage.attribute(.foregroundColor, at: text.range(of: "let").location, effectiveRange: nil))
            XCTAssertNotNil(brew)
            XCTAssertNotEqual(brew, keyword, "dark: \(dark)")
        }
    }

    /// Links were marked a run-loop turn after the fill, so switching notes
    /// drew the URL inside an `<img>` tag in the code colour for one frame and
    /// then in the link's. They are now in place when `fill` returns.
    @MainActor
    func testFillMarksLinksBeforeTheFirstDraw() async throws {
        let body = "Text <img src=\"https://miaoyan.app/cat.png\" width=\"300\"> after"
        let note = makeNote("img-link.md", body: body)
        await note.ensureContentLoadedAsync()
        XCTAssertTrue(note.isContentLoaded)
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        editor.isShellHosted = true
        editor.textStorage?.delegate = editor.textStorage
        editor.fill(note: note)

        let storage = try XCTUnwrap(editor.textStorage)
        XCTAssertEqual(storage.string, body)
        let at = (body as NSString).range(of: "https://").location
        XCTAssertNotNil(storage.attribute(.link, at: at, effectiveRange: nil))
    }

    /// A refill of the open note while the list search still holds a query
    /// (split toggle, reload from disk, appearance change) leaves the caret
    /// where the user is typing; only a search hit opens at the first match.
    @MainActor
    func testARefillWithAQueryInTheSearchFieldKeepsTheCaret() async throws {
        let body = String(repeating: "filler line\n", count: 200) + "the Zebra here\n"
        let note = makeNote("refill-search.md", body: body)
        await note.ensureContentLoadedAsync()
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        editor.isShellHosted = true
        editor.shellSearchText = { "zebra" }
        editor.fill(note: note, options: .silent)
        editor.setSelectedRange(NSRange(location: 5, length: 0))

        editor.fill(note: note, options: FillOptions(highlight: true, saveTyping: false, force: true, needScrollToCursor: true))
        XCTAssertNotEqual(editor.selectedRange().location, (body as NSString).range(of: "Zebra").location)

        editor.fill(note: note, options: .searchHit)
        XCTAssertEqual(editor.selectedRange().location, (body as NSString).range(of: "Zebra").location)
    }

    @MainActor
    func testRefusesCrossNoteWholeBufferSave() {
        let noteA = makeNote("a.md", body: "AAA original")
        let noteB = makeNote("b.md", body: "BBB original")
        let editor = EditTextView(frame: .zero)

        // Simulate the preview-mode desync: buffer holds B while a save
        // targets A (Cmd+S / window-close / duplicate after a list switch).
        editor.publishStorage(NSAttributedString(string: "BBB original"), owner: noteB)
        editor.saveTextStorageContent(to: noteA)

        XCTAssertEqual(noteA.content.string, "AAA original", "cross-note save must be refused, not overwrite the target")
        XCTAssertEqual(noteB.content.string, "BBB original", "the buffer owner must stay untouched")
    }

    @MainActor
    func testAllowsSaveWhenOwnerMatches() {
        let noteB = makeNote("b.md", body: "BBB original")
        let editor = EditTextView(frame: .zero)

        editor.publishStorage(NSAttributedString(string: "BBB edited"), owner: noteB)
        editor.saveTextStorageContent(to: noteB)

        XCTAssertEqual(noteB.content.string, "BBB edited")
    }

    @MainActor
    func testAllowsSaveToDifferentInstanceWithSameURL() {
        // Ownership is keyed by file identity, not object identity, so a
        // reloaded Note instance for the same file must still be writable.
        let noteB1 = makeNote("b.md", body: "BBB original")
        let noteB2 = makeNote("b.md", body: "BBB original")
        let editor = EditTextView(frame: .zero)

        editor.publishStorage(NSAttributedString(string: "BBB edited"), owner: noteB1)
        editor.saveTextStorageContent(to: noteB2)

        XCTAssertEqual(noteB2.content.string, "BBB edited")
    }

    @MainActor
    func testRefusesSaveFromClearedBuffer() {
        let noteA = makeNote("a.md", body: "AAA original")
        let editor = EditTextView(frame: .zero)

        editor.publishStorage(NSAttributedString(), owner: nil)
        editor.saveTextStorageContent(to: noteA)

        XCTAssertEqual(noteA.content.string, "AAA original", "an ownerless (cleared) buffer must never be persisted")
    }

    /// A note's fill reset the typing attributes to the font alone, so text
    /// typed or expanded before the caret moved had no line height: `/video`
    /// and Tab put its two wrapped lines closer than the rest of the note,
    /// and the caret drawn at the note's height looked a line up.
    @MainActor
    func testTextTypedOrExpandedAfterAFillKeepsTheLineHeight() async throws {
        let body = "Line above.\n\n"
        let note = makeNote("typing.md", body: body)
        await note.ensureContentLoadedAsync()
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        editor.isShellHosted = true
        editor.fill(note: note)
        let height = NSTextStorage.getParagraphStyle().minimumLineHeight
        XCTAssertGreaterThan(height, 0)
        XCTAssertEqual((editor.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight, height)

        let end = (body as NSString).length
        editor.setSelectedRange(NSRange(location: end, length: 0))
        editor.insertText("/video", replacementRange: editor.selectedRange())
        let tab = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: UInt16(kVK_Tab)))
        editor.keyDown(with: tab)
        let storage = try XCTUnwrap(editor.textStorage)
        XCTAssertTrue(storage.string.hasSuffix("</video>"), storage.string)
        for at in [end, storage.length - 1] {
            XCTAssertEqual((storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.minimumLineHeight, height, "at \(at)")
        }
    }

    /// Edit > Undo with the split preview focused went to the list's undo
    /// manager and did nothing, so a click on the preview left the note's
    /// typing out of reach until the next edit in the editor.
    @MainActor
    func testWindowUndoReachesTheNoteOutsideTheEditor() async throws {
        let note = makeNote("undo.md", body: "Body")
        await note.ensureContentLoadedAsync()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        editor.isShellHosted = true
        let preview = NSView(frame: NSRect(x: 400, y: 0, width: 400, height: 400))
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        for view in [editor, preview, table, field] { window.contentView?.addSubview(view) }
        editor.fill(note: note)
        XCTAssertTrue(editor.isEditable)
        let list = UndoManager()
        func route(_ responder: NSResponder?) -> UndoManager {
            EditTextView.windowUndoManager(firstResponder: responder, inList: responder === table, editor: editor, list: list)
        }

        XCTAssertTrue(route(preview) === note.undoManager)
        XCTAssertTrue(route(window) === note.undoManager)
        XCTAssertTrue(route(nil) === note.undoManager)
        XCTAssertTrue(route(field) === list, "another text field keeps its own undo")
        XCTAssertTrue(route(table) === note.undoManager, "a list with nothing to put back")

        list.registerUndo(withTarget: self) { _ in }
        XCTAssertTrue(route(table) === list, "a delete to put back stays with the list")
        XCTAssertTrue(route(preview) === note.undoManager)

        editor.isHidden = true
        XCTAssertTrue(route(preview) === list, "hidden text is not undone")
    }

    /// Editing or undoing inside a contiguous block runs `highlightMarkdown`
    /// over up to ±8 surrounding paragraphs (`expandedSyntaxContextRange`),
    /// stripping `.link` from `<img src="https://…">` and `<https://…>` lines
    /// unless auto-links are restored in the same pass.
    @MainActor
    func testHTMLTableImageAndAutolinkKeepLinkHighlightAcrossEditsAndUndo() async throws {
        let body = """
            <table>
              <tr>
                <td width="28%">
                  <img src="https://cdn.fliggy.com/pic/d9glaV14.png" width="400" />
                </td>
                <td width="28%">
                  <img src="https://cdn.fliggy.com/pic/ESS6rE23.png" width="400" />
                </td>
                <td width="28%">
                  <img src="https://cdn.fliggy.com/pic/f9afRp33.png" width="400" />
                </td>
                <td width="14%">
                  <img src="https://cdn.fliggy.com/pic/OvINsg42.png" width="200" />
                </td>
              </tr>
            </table>

            **Pake**
            <https://pake.run>
            Notes right above the image.
            <img src="https://cdn.tw93.fun/notes/3_2128020602380582912.jpg" width="800" />
            """
        let note = makeNote("links-edit.md", body: body)
        await note.ensureContentLoadedAsync()

        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        editor.isShellHosted = true
        editor.textStorage?.delegate = editor.textStorage
        editor.fill(note: note)

        let storage = try XCTUnwrap(editor.textStorage)
        let urls = [
            "https://cdn.fliggy.com/pic/d9glaV14.png",
            "https://cdn.fliggy.com/pic/ESS6rE23.png",
            "https://cdn.fliggy.com/pic/f9afRp33.png",
            "https://cdn.fliggy.com/pic/OvINsg42.png",
            "https://pake.run",
            "https://cdn.tw93.fun/notes/3_2128020602380582912.jpg",
        ]
        func assertAllLinksHighlighted(_ stage: String) {
            let ns = storage.string as NSString
            for url in urls {
                let range = ns.range(of: url)
                XCTAssertNotEqual(range.location, NSNotFound, "\(stage): missing \(url)")
                XCTAssertNotNil(
                    storage.attribute(.link, at: range.location, effectiveRange: nil),
                    "\(stage): lost .link on \(url)"
                )
            }
        }
        assertAllLinksHighlighted("initial fill")

        // Edit near the bottom of the HTML table without going through keyDown's link timer.
        let tableClose = (storage.string as NSString).range(of: "</table>")
        editor.insertText(" ", replacementRange: NSRange(location: tableClose.location, length: 0))
        assertAllLinksHighlighted("after editing inside table")

        // Edit prose in the Pake block, then Command-Z (undo) through NSUndoManager.
        editor.breakUndoCoalescing()
        let proseRange = (storage.string as NSString).range(of: "Notes right above")
        editor.insertText("Edited ", replacementRange: NSRange(location: proseRange.location, length: 0))
        assertAllLinksHighlighted("after editing prose above img and below autolink")

        note.undoManager.undo()
        assertAllLinksHighlighted("after Command-Z undo")
    }

    /// Opening a note marked its links twice. The highlighter's own pass
    /// leaves the note exactly as a second one does, `<img>` addresses
    /// included, and a text file and a long note still get their links.
    @MainActor
    func testOneLinkPassOnOpeningLeavesWhatTwoDid() async throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        let links = """
            ---
            source: https://front.example/a
            ---
            # Title https://head.example/b
            Bare https://bare.example/c?x=1&y=2, www.bare.example and miaoyan://goto/Plan
            <https://auto.example/d> and [text](https://inline.example/e) and [f](/files/a.pdf)
            ![](/i/pic.png) [[Note]] `https://code.example` [https://in.example](https://out.example)
            > quote https://quote.example [ref]: https://ref.example
            <img src="https://img.example/one.png" width="800"><img src="/i/two.png"> <a href="https://a.example">x</a>
            | https://cell.example | ==https://mark.example== **https://bold.example** |
            | --- | --- |

            ```html
            <img src="https://fence.example/three.png">
            ```

            """
        let long = links + String(repeating: "a line of prose under the links\n", count: 2100)
        for (name, body) in [("links.md", links), ("links.txt", links), ("long.md", long)] {
            let note = makeNote(name, body: body)
            await note.ensureContentLoadedAsync()
            let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
            editor.isShellHosted = true
            editor.textStorage?.delegate = editor.textStorage
            editor.fill(note: note)
            let storage = try XCTUnwrap(editor.textStorage)
            let once = NSAttributedString(attributedString: storage)
            for address in ["https://bare.example/c", "https://img.example/one.png", "/i/two.png"] {
                let at = storage.mutableString.range(of: address).location
                XCTAssertNotNil(once.attribute(.link, at: at, effectiveRange: nil), "\(address) in \(name)")
            }
            NotesTextProcessor(storage: storage, range: NSRange(location: 0, length: storage.length)).highlightLinks()
            XCTAssertTrue(once.isEqual(to: storage), "\(name): a second pass changes nothing")
        }
    }
}
