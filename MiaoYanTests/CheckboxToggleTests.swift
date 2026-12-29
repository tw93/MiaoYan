import WebKit
import XCTest

@testable import MiaoYan

/// What the preview's page posts for a click on the box at `line`.
final class PreviewTick: WKScriptMessage {
    private let line: Int
    private let wasTicked: Bool
    private weak var page: WKWebView?

    @MainActor
    init(line: Int, wasTicked: Bool = false, page: WKWebView) {
        self.line = line
        self.wasTicked = wasTicked
        self.page = page
        super.init()
    }

    override var body: Any { "line:\(line):\(wasTicked ? "x" : " ")" }
    override var webView: WKWebView? { page }
}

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

    // MARK: - Ticks from the page

    /// An editor and the preview of `text` in one window, as the app's holds
    /// them. `covered` is the preview alone, the editor behind it.
    @MainActor
    private final class Panes {
        let host = EditorHost()
        let preview: MPreviewView
        let note: Note
        private let window: NSWindow
        private let previous = (UserDefaultsManagement.preview, UserDefaultsManagement.splitViewMode, EditTextView.note)

        init(_ text: String, named name: String = "note.md", inTrash: Bool = false, covered: Bool, in folder: URL) throws {
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            note = Note(url: url, with: Project(url: folder, label: "tasks", isTrash: inTrash, isRoot: !inTrash))
            note.load()
            UserDefaultsManagement.preview = false
            UserDefaultsManagement.splitViewMode = false
            host.show(note)
            preview = MPreviewView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), note: note, closure: nil)
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(host.scrollView)
            window.contentView?.addSubview(preview)
            note.undoManager.removeAllActions()
            if covered { cover() }
        }

        var editor: EditTextView { host.textView }

        func cover() {
            UserDefaultsManagement.preview = true
            editor.isEditable = false
        }

        func uncover() {
            UserDefaultsManagement.preview = false
            editor.isEditable = true
        }

        func type(_ text: String) {
            editor.breakUndoCoalescing()
            note.undoManager.beginUndoGrouping()
            editor.insertText(text, replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
            note.undoManager.endUndoGrouping()
        }

        func tick(line: Int, wasTicked: Bool = false) {
            note.undoManager.beginUndoGrouping()
            HandlerCheckbox().userContentController(WKUserContentController(), didReceive: PreviewTick(line: line, wasTicked: wasTicked, page: preview))
            note.undoManager.endUndoGrouping()
        }

        /// Waits until the page answers `condition` with true.
        func wait(_ condition: String) async throws {
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                if (try? await preview.evaluateJavaScript(condition) as? Bool) == true { return }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTFail("timed out waiting for \(condition)")
        }

        /// Clicks the box at `index` on the page and gives the app time to answer.
        func click(_ index: Int) async throws {
            _ = try await preview.evaluateJavaScript("\(Self.boxes)[\(index)].click(); true")
            try await Task.sleep(nanoseconds: 200_000_000)
        }

        static let boxes = "document.querySelectorAll('#write input[type=checkbox][data-line]')"
        static func ticked(_ states: Bool...) -> String {
            "[...\(boxes)].map((b) => b.checked).join() === '\(states.map(String.init).joined(separator: ","))'"
        }

        func close() {
            note.discardPendingSave()
            note.undoManager.groupsByEvent = true
            (UserDefaultsManagement.preview, UserDefaultsManagement.splitViewMode, EditTextView.note) = previous
            window.contentView = nil
        }
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Checkbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A tick beside the editor goes into the text being typed, and the
    /// typing goes on where it was.
    @MainActor
    func testATickBesideTheEditorLeavesTheTypingAndItsCaret() throws {
        let panes = try Panes("- [ ] task\n", covered: false, in: makeFolder())
        defer { panes.close() }
        panes.type("unsaved")
        panes.tick(line: 1)
        XCTAssertEqual(panes.editor.string, "- [x] task\nunsaved")
        XCTAssertEqual(panes.editor.selectedRange(), NSRange(location: 18, length: 0))
        panes.editor.insertText(" words", replacementRange: panes.editor.selectedRange())
        XCTAssertEqual(panes.note.content.string, "- [x] task\nunsaved words")
    }

    /// Letters being composed are in the editor and not yet in the note: the
    /// note's older text was ticked, and the letters then went back over it.
    @MainActor
    func testATickWaitsForLettersBeingComposed() throws {
        let panes = try Panes("- [ ] task\n", covered: false, in: makeFolder())
        defer { panes.close() }
        panes.editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 11, length: 0))
        XCTAssertTrue(panes.editor.hasMarkedText())
        HandlerCheckbox().userContentController(WKUserContentController(), didReceive: PreviewTick(line: 1, page: panes.preview))
        XCTAssertFalse(panes.note.hasPendingSave && panes.note.content.string.contains("[x]"), "note and editor would hold different texts")
        XCTAssertTrue(panes.editor.hasMarkedText())
    }

    /// A tick in the preview went to the note alone, so the editor behind it
    /// kept the old text, which was written back over the tick when another
    /// note was opened for editing, and Command-Z could not take it back.
    @MainActor
    func testATickInThePreviewReachesTheEditorBehindIt() throws {
        let panes = try Panes("- [ ] task\n", covered: false, in: makeFolder())
        defer { panes.close() }
        panes.note.undoManager.groupsByEvent = false
        panes.type("typed")
        panes.cover()
        panes.tick(line: 1)
        XCTAssertEqual(panes.note.content.string, "- [x] task\ntyped")
        XCTAssertEqual(panes.editor.string, "- [x] task\ntyped")
        XCTAssertFalse(panes.editor.isEditable, "the covered editor takes no typing")
        panes.uncover()
        panes.note.undoManager.undo()
        XCTAssertEqual(panes.editor.string, "- [ ] task\ntyped")
        panes.note.undoManager.undo()
        XCTAssertEqual(panes.editor.string, "- [ ] task\n")
    }

    /// Behind the preview the editor may hold older text than the note (a
    /// sync, a rename's links). A tick is made in the note's, never in that.
    @MainActor
    func testATickNeverBringsBackTheHiddenEditorsOlderText() throws {
        let panes = try Panes("- [ ] task\nold", covered: true, in: makeFolder())
        defer { panes.close() }
        panes.note.content = NSMutableAttributedString(string: "from the phone\n\n- [ ] task\nnew")
        panes.tick(line: 3)
        XCTAssertEqual(panes.note.content.string, "from the phone\n\n- [x] task\nnew")
        XCTAssertEqual(panes.editor.string, "from the phone\n\n- [x] task\nnew")
    }

    /// The page can still show a note after the list has gone on to the next.
    @MainActor
    func testATickOnThePageGoesToItsNoteAfterTheListMovedOn() async throws {
        let folder = try makeFolder()
        let panes = try Panes("- [ ] task\n", covered: true, in: folder)
        defer { panes.close() }
        let next = Note(url: folder.appendingPathComponent("next.md"), with: panes.note.project)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, panes.preview.displayedNote == nil || panes.preview.isShowingEarlierPage { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertTrue(panes.preview.displayedNote === panes.note)
        EditTextView.note = next
        panes.tick(line: 1)
        XCTAssertEqual(panes.note.content.string, "- [x] task\n")
        XCTAssertTrue(panes.note.hasPendingSave)
        XCTAssertEqual(panes.editor.string, "- [x] task\n")
        XCTAssertEqual(next.content.string, "")
    }

    /// The editor does not tick a task in the Trash, and neither does the
    /// preview, whose box goes back; the note was written before.
    @MainActor
    func testATickInTheTrashIsRefusedAndTheBoxGoesBack() async throws {
        for (inTrash, bytes) in [(true, "- [ ] task\n"), (false, "- [ ] task\n")] {
            let panes = try Panes(bytes, inTrash: inTrash, covered: true, in: makeFolder())
            defer { panes.close() }
            let box = "document.querySelector('#write input[type=checkbox][data-line]')"
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline, (try? await panes.preview.evaluateJavaScript("!!\(box)") as? Bool) != true {
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            _ = try await panes.preview.evaluateJavaScript("\(box).click(); true")
            try await Task.sleep(nanoseconds: 300_000_000)
            let state = try await panes.preview.evaluateJavaScript("[\(box).checked, \(box).parentNode.classList.contains('strike')]") as? [Bool]
            XCTAssertEqual(state, [!inTrash, !inTrash], "in the Trash: \(inTrash)")
            XCTAssertEqual(panes.note.content.string, inTrash ? "- [ ] task\n" : "- [x] task\n")
            XCTAssertEqual(panes.note.hasPendingSave, !inTrash)
        }
    }

    /// The page trails the note by a moment. A line added above since it was
    /// drawn put its neighbour under the click, and that one was ticked.
    @MainActor
    func testATickNeverLandsOnTheTaskBesideIt() async throws {
        let panes = try Panes("- [ ] first\n- [ ] second\n", covered: false, in: makeFolder())
        defer { panes.close() }
        try await panes.wait(Panes.ticked(false, false))
        panes.editor.insertText("- [ ] zero\n", replacementRange: NSRange(location: 0, length: 0))
        try await panes.click(1)
        XCTAssertEqual(panes.note.content.string, "- [ ] zero\n- [ ] first\n- [ ] second\n")
        // The page catches up, and the click then means what it shows.
        try await panes.wait(Panes.ticked(false, false, false))
        try await panes.click(2)
        XCTAssertEqual(panes.note.content.string, "- [ ] zero\n- [ ] first\n- [x] second\n")
        // Nor does a box whose tick the note no longer agrees with.
        panes.tick(line: 3, wasTicked: false)
        XCTAssertEqual(panes.note.content.string, "- [ ] zero\n- [ ] first\n- [x] second\n")
        panes.tick(line: 3, wasTicked: true)
        XCTAssertEqual(panes.note.content.string, "- [ ] zero\n- [ ] first\n- [ ] second\n")
    }

    /// The old page can still be clicked until the new one is on screen, and
    /// its line numbers would be read against the new text.
    @MainActor
    func testATickFromAPageBeingReplacedIsRefused() async throws {
        let panes = try Panes("- [ ] first\n", covered: true, in: makeFolder())
        defer { panes.close() }
        try await panes.wait(Panes.ticked(false))
        let synced = "- [ ] added on the phone\n- [ ] first\n"
        panes.note.content = NSMutableAttributedString(string: synced)
        panes.preview.load(note: panes.note, force: true)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, !panes.preview.isShowingEarlierPage { await Task.yield() }
        XCTAssertTrue(panes.preview.isShowingEarlierPage)
        panes.tick(line: 1)
        XCTAssertEqual(panes.note.content.string, synced)
        try await panes.wait(Panes.ticked(false, false))
        XCTAssertFalse(panes.preview.isShowingEarlierPage)
        try await panes.click(1)
        XCTAssertEqual(panes.note.content.string, "- [ ] added on the phone\n- [x] first\n")
    }

    /// The page ticked its box itself and still counted the block as it was
    /// rendered, so a sync that took the tick back changed nothing on it.
    @MainActor
    func testATickTakenBackByASyncLeavesThePageToo() async throws {
        let panes = try Panes("- [ ] task\n", covered: true, in: makeFolder())
        defer { panes.close() }
        try await panes.wait(Panes.ticked(false))
        try await panes.click(0)
        XCTAssertEqual(panes.note.content.string, "- [x] task\n")
        try await panes.wait(Panes.ticked(true))
        panes.note.content = NSMutableAttributedString(string: "- [ ] task\n")
        panes.preview.updateContent(note: panes.note)
        try await panes.wait(Panes.ticked(false))
    }

    /// Letters still being composed when the preview came up are in no note
    /// yet, and a tick would have replaced the text they sit in.
    @MainActor
    func testATickInThePreviewWaitsForLettersBeingComposedBehindIt() throws {
        let panes = try Panes("- [ ] task\n", covered: false, in: makeFolder())
        defer { panes.close() }
        panes.editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 11, length: 0))
        // The mode changes first; closing the editor to typing, which ends
        // the composing, comes with the page.
        UserDefaultsManagement.preview = true
        XCTAssertTrue(panes.editor.isActivelyComposingIME)
        panes.tick(line: 1)
        XCTAssertEqual(panes.note.content.string, "- [ ] task\n")
        XCTAssertTrue(panes.editor.string.contains("ni"))
    }

    @MainActor
    func testATickLeavesANoteThatCouldNotBeReadAlone() throws {
        let panes = try Panes("- [ ] task\n", covered: true, in: makeFolder())
        defer { panes.close() }
        var damaged = Data("- [ ] \u{4F60}\u{597D}\u{4E16}\u{754C}".utf8)
        damaged.append(0xFF)
        try damaged.write(to: panes.note.url)
        panes.note.forceReload()
        XCTAssertTrue(panes.note.loadFailed)
        let before = (panes.note.content.string, panes.editor.string)
        panes.tick(line: 1)
        XCTAssertEqual(panes.note.content.string, before.0)
        XCTAssertEqual(panes.editor.string, before.1)
        XCTAssertFalse(panes.note.needsSave)
    }
}
