import AppKit
import Carbon.HIToolbox
import XCTest

@testable import MiaoYan

/// What the editor's buffer keeps through a refill, Format and a preview, and
/// the split view's scroll sync.
final class EditorBufferTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanEditorBufferTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    @MainActor
    private func makeLoadedNote(_ name: String, body: String) -> Note {
        let url = tempDir.appendingPathComponent(name)
        try? body.write(to: url, atomically: true, encoding: .utf8)
        let project = Project(url: tempDir, label: "test", isRoot: true)
        let note = Note(url: url, with: project)
        note.content = NSMutableAttributedString(string: body)
        note.markContentAsLoaded()
        note.loadModifiedLocalAt()
        return note
    }

    /// The editing mode for the length of a test; the modes are one setting underneath.
    @MainActor
    private func setMode(preview: Bool = false, split: Bool = false) {
        let previous = (UserDefaultsManagement.preview, UserDefaultsManagement.splitViewMode, EditTextView.note)
        UserDefaultsManagement.preview = preview
        UserDefaultsManagement.splitViewMode = split
        addTeardownBlock { @MainActor in
            UserDefaultsManagement.preview = previous.0
            UserDefaultsManagement.splitViewMode = previous.1
            EditTextView.note = previous.2
        }
    }

    /// Command-S while the preview shows: the hidden editor still holds the
    /// text from before a task was ticked there, and copying it back undid
    /// the tick.
    @MainActor
    func testSaveInPreviewKeepsATickMadeThere() throws {
        setMode()
        let note = makeLoadedNote("tick.md", body: "- [ ] buy milk")
        defer { note.discardPendingSave() }
        let host = EditorHost()
        host.show(note)
        let controller = host.windowController(selecting: note)
        UserDefaultsManagement.preview = true

        note.save(content: NSMutableAttributedString(string: "- [x] buy milk"))
        XCTAssertEqual(host.textView.string, "- [ ] buy milk")
        let save = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: UInt16(kVK_ANSI_S)))
        XCTAssertFalse(controller.handleKeyDown(with: save))

        XCTAssertEqual(note.content.string, "- [x] buy milk")
    }

    /// Closing `**bold**` changed the face of its marks, so the words between
    /// them jumped to the left (maintainer, 2026-12-25). Typed one character
    /// at a time, nothing before the caret may move, whatever the syntax.
    @MainActor
    func testTypingNeverMovesTheTextBeforeIt() throws {
        let previous = UserDefaultsManagement.fontName
        defer { UserDefaultsManagement.fontName = previous }
        for face in [previous, "Times New Roman"] {
            UserDefaultsManagement.fontName = face
            try checkTypingMovesNothing(in: face)
        }
    }

    @MainActor
    private func checkTypingMovesNothing(in face: String) throws {
        setMode()
        let lines = [
            "- **多少啊** 后面", "字*斜体*字", "a ***both*** b", "__bold__ and _it_ x", "~~删掉~~ 了", "==高亮== 了",
            "用 `code*a` 和 ``a`b`` 好", "看[链接](https://a.b/c_d#e)吧", "![图](/i/a_b.png) x", "见[[笔记]]吧", "脚注[^1] x",
            "- [ ] 待办 x", "- [x] 做完 x", "* 星 x", "+ 加 x", "1. 第一 x", "12) x", "> 引用 **粗** x", "> > 深 x",
            "# 标题 *斜* #", "## 二 ##", "<https://a.b/c> x", "<span class=\"a#b\">x</span> *y*", "<!-- 注 # --> x",
            "公式 $a_1*b$ x", "```js``` x", "2 * 3 * 4", "C# 和 F# [x] (y)", "标题\n--- x", "标题\n=== x", "**粗[链](u)** x", "😀 *a* 1️⃣ x",
        ]
        let note = makeLoadedNote("typing.md", body: "")
        defer { note.discardPendingSave() }
        let host = EditorHost()
        host.show(note)
        let storage = try XCTUnwrap(host.textView.textStorage)
        let manager = try XCTUnwrap(host.textView.layoutManager)
        let container = try XCTUnwrap(host.textView.textContainer)
        func positions() -> [CGPoint] {
            manager.ensureLayout(for: container)
            return (0..<storage.length).map { index in
                let glyph = manager.glyphIndexForCharacter(at: index)
                let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let place = manager.location(forGlyphAt: glyph)
                return CGPoint(x: line.minX + place.x, y: line.minY)
            }
        }
        for line in lines {
            host.show(note)
            XCTAssertEqual(storage.length, 0)
            var before: [CGPoint] = []
            var typed = ""
            for character in line {
                typed.append(character)
                // The storage as the editor's typing leaves it, without the pairs and lists it adds.
                let attributes = host.textView.typingAttributes
                storage.replaceCharacters(
                    in: NSRange(location: storage.length, length: 0), with: NSAttributedString(string: String(character), attributes: attributes))
                let now = positions()
                if let moved = before.indices.first(where: { abs(before[$0].x - now[$0].x) > 0.01 || abs(before[$0].y - now[$0].y) > 0.01 }) {
                    XCTFail("\(face): \(typed.debugDescription) moved character \(moved) by \(now[moved].x - before[moved].x), \(now[moved].y - before[moved].y)")
                }
                before = now
            }
        }
        guard face != "Times New Roman" else { return }
        XCTAssertNotEqual(
            ("*" as NSString).size(withAttributes: [.font: NotesTextProcessor.markupFont]).width,
            ("*" as NSString).size(withAttributes: [.font: NotesTextProcessor.font]).width,
            "with one width for both faces the check above proves nothing")
    }

    /// Every link and list item was an edit of its own as a long note opened,
    /// and the window stood empty for seconds while each was gone over.
    @MainActor
    func testALongNoteOpensInAFewEdits() throws {
        setMode()
        let body = (0..<2100).map { "- item \($0) https://example.com/\($0)" }.joined(separator: "\n")
        let note = makeLoadedNote("long.md", body: body)
        defer { note.discardPendingSave() }
        let host = EditorHost()
        let storage = try XCTUnwrap(host.textView.textStorage)
        var edits = 0
        let observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil) { _ in
            edits += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        host.show(note)
        XCTAssertLessThan(edits, 20)
        let last = storage.length - 1
        XCTAssertNotNil(storage.attribute(.link, at: last, effectiveRange: nil))
        let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: last, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertGreaterThan(style.headIndent, 0)
        XCTAssertEqual(style.lineSpacing, NSTextStorage.getParagraphStyle().lineSpacing)
    }

    /// New text from disk keeps the caret where it was, clamped to the new length.
    @MainActor
    func testRefillWithNewTextKeepsTheCaret() async throws {
        setMode()
        let note = makeLoadedNote("outside.md", body: "line one\nline two\nline three")
        defer { note.discardPendingSave() }
        let host = EditorHost()
        host.show(note)
        let controller = host.windowController(selecting: note)
        for (caret, text, kept) in [(9, "line one\nline 2\nline three", 9), (20, "short", 5)] {
            host.textView.setSelectedRange(NSRange(location: caret, length: 0))
            note.content = NSMutableAttributedString(string: text)
            controller.refillEditArea(force: true, suppressSave: true, keepPlace: true)
            for _ in 0..<100 where host.textView.string != text { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertEqual(host.textView.string, text)
            XCTAssertEqual(host.textView.selectedRange(), NSRange(location: kept, length: 0))
        }
    }

    /// Prettier runs off the main thread; text typed meanwhile was replaced
    /// by the formatted copy of the older text when the result came back.
    @MainActor
    func testTypingWhileFormattingKeepsTheTypedText() async throws {
        setMode()
        let note = makeLoadedNote("format.md", body: "#   Title\n\n*   item")
        defer { note.discardPendingSave() }
        let host = EditorHost()
        host.show(note)
        let controller = host.windowController(selecting: note)

        controller.formatText()
        XCTAssertTrue(controller.isFormatting)
        let end = (host.textView.string as NSString).length
        host.textView.insertText(" typed", replacementRange: NSRange(location: end, length: 0))
        for _ in 0..<800 where controller.isFormatting { try await Task.sleep(nanoseconds: 25_000_000) }

        XCTAssertFalse(controller.isFormatting)
        XCTAssertEqual(host.textView.string, "#   Title\n\n*   item typed")
        XCTAssertEqual(note.content.string, "#   Title\n\n*   item typed")
    }

    /// Format wrote straight into the storage, so it was not on the undo
    /// stack: Command-Z after it replayed the earlier typing at stale ranges
    /// in the reformatted text. One undo now gives back the text from before
    /// Format, and the next one the text from before the typing.
    @MainActor
    func testUndoAfterFormatRestoresTheTextBeforeIt() async throws {
        setMode()
        let note = makeLoadedNote("undo-format.md", body: "#   Title\n\n*   item")
        defer { note.discardPendingSave() }
        let host = EditorHost()
        host.show(note)
        let controller = host.windowController(selecting: note)
        let undo = try XCTUnwrap(host.textView.undoManager)
        // The test host never ends the event group a key press would end, so
        // each step here is its own group, as each event is in the app.
        undo.groupsByEvent = false
        defer { undo.groupsByEvent = true }
        undo.removeAllActions()
        undo.beginUndoGrouping()
        let end = (host.textView.string as NSString).length
        host.textView.insertText(" typed", replacementRange: NSRange(location: end, length: 0))
        undo.endUndoGrouping()

        undo.beginUndoGrouping()
        controller.formatText()
        for _ in 0..<800 where controller.isFormatting { try await Task.sleep(nanoseconds: 25_000_000) }
        undo.endUndoGrouping()
        let formatted = host.textView.string
        XCTAssertNotEqual(formatted, "#   Title\n\n*   item typed", "Prettier changed the text")

        undo.undo()
        XCTAssertEqual(host.textView.string, "#   Title\n\n*   item typed")
        XCTAssertEqual(note.content.string, "#   Title\n\n*   item typed")
        undo.undo()
        XCTAssertEqual(host.textView.string, "#   Title\n\n*   item")
        undo.redo()
        undo.redo()
        XCTAssertEqual(host.textView.string, formatted)
    }

    /// A note with damaged UTF-8 opens read-only, and Duplicate used to skip
    /// it without a word. It is copied with the bad bytes as U+FFFD, and the
    /// original file keeps its bytes.
    @MainActor
    func testDuplicateCopiesADamagedNoteAndLeavesItsFile() throws {
        setMode()
        let url = tempDir.appendingPathComponent("damaged.md")
        var bytes = Data("# 你好世界".utf8)
        bytes.append(0xFF)
        bytes.append(Data("\n".utf8))
        try bytes.write(to: url)
        let damaged = Note(url: url, with: Project(url: tempDir, label: "test", isRoot: true))
        damaged.load()
        XCTAssertTrue(damaged.loadFailed)
        let host = EditorHost()
        let controller = host.windowController(selecting: damaged)
        let known = Set(controller.storage.noteList.map(ObjectIdentifier.init))
        defer { controller.storage.noteList.removeAll { !known.contains(ObjectIdentifier($0)) } }

        controller.duplicate(self)

        let files = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != "damaged.md" }
        XCTAssertEqual(files.count, 1, "\(files)")
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(files.first), encoding: .utf8), "# 你好世界\u{FFFD}\n")
        XCTAssertEqual(try Data(contentsOf: url), bytes, "the original keeps its bytes")
    }

    /// Leaving preview put the editor back by a ratio of its scroll range,
    /// which first laid out the whole note (about 250 ms on a 1 MB note).
    /// It goes back to the source line that was at the top, laying out only
    /// as far as that line and one screen below it.
    @MainActor
    func testTheEditorGoesBackToItsLineWithoutLayingOutTheNote() throws {
        setMode()
        let body = (1...3000).map { "Paragraph \($0) of a note long enough that laying all of it out shows." }.joined(separator: "\n\n")
        let note = makeLoadedNote("long.md", body: body)
        defer { note.discardPendingSave() }
        let host = EditorHost()
        host.show(note)
        let controller = host.windowController(selecting: note)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        host.scrollView.frame = window.contentLayoutRect
        window.contentView = host.scrollView
        host.scrollView.layoutSubtreeIfNeeded()
        let textView = host.textView
        let clip = host.scrollView.contentView
        let starts = SplitViewMath.lineStarts(of: textView.string)
        let line = 400
        // Laid out to a few screens past the line, as a reader scrolling there would.
        let layout = try XCTUnwrap(textView.layoutManager)
        layout.ensureLayout(forCharacterRange: NSRange(location: 0, length: starts[line + 200]))
        let y = try XCTUnwrap(textView.documentY(ofSourceLine: line, fraction: 0, lineStarts: starts))
        clip.setBoundsOrigin(NSPoint(x: 0, y: y))
        host.scrollView.reflectScrolledClipView(clip)
        let before = try XCTUnwrap(controller.editorTopPlace())
        XCTAssertEqual(before.line, line)

        // The layout is thrown out, as after any change made in preview.
        clip.setBoundsOrigin(.zero)
        let length = (textView.string as NSString).length
        layout.invalidateLayout(forCharacterRange: NSRange(location: 0, length: length), actualCharacterRange: nil)
        controller.scrollEditor(toTopPlace: before)

        let after = try XCTUnwrap(controller.editorTopPlace())
        XCTAssertEqual(after.line, before.line, "the editor opens on the line it showed")
        XCTAssertEqual(after.fraction, before.fraction, accuracy: 0.01)
        XCTAssertLessThan(layout.firstUnlaidCharacterIndex(), length / 2, "only the part above the line and one screen is laid out")
    }

    @MainActor
    func testANewLineOrAPasteRefreshesTheSplitPreviewAtOnce() {
        XCTAssertEqual(EditTextView.splitPreviewDelay(for: "a"), 0.15)
        XCTAssertEqual(EditTextView.splitPreviewDelay(for: nil), 0.15)
        XCTAssertEqual(EditTextView.splitPreviewDelay(for: ""), 0.15)
        XCTAssertEqual(EditTextView.splitPreviewDelay(for: "\n"), 0)
        XCTAssertEqual(EditTextView.splitPreviewDelay(for: "pasted"), 0)
        // One composed CJK character is one key.
        XCTAssertEqual(EditTextView.splitPreviewDelay(for: "\u{4E2D}"), 0.15)
    }

    /// A fast scroll to the end left the preview a third of the way up: the
    /// editor's scrolls were ignored for 50ms after each sync and nothing
    /// followed the last of them, so the preview stayed where the editor
    /// had been a moment before it stopped, until the next scroll.
    @MainActor
    func testThePreviewFollowsTheLastScrollOfAFastGesture() async throws {
        final class Recorder: MPreviewView {
            var calls: [(line: CGFloat, end: (line: CGFloat, pull: CGFloat)?)] = []
            override func scrollToLine(_ line: CGFloat, fallbackRatio: CGFloat? = nil, end: (line: CGFloat, pull: CGFloat)? = nil) {
                calls.append((line, end))
            }
        }
        setMode()
        let body = (1...200).map { "line \($0)" }.joined(separator: "\n")
        let note = makeLoadedNote("fast.md", body: body)
        defer { note.discardPendingSave() }
        let host = EditorHost()
        host.scrollView.frame = NSRect(x: 0, y: 0, width: 420, height: 300)
        host.show(note)
        host.scrollView.layoutSubtreeIfNeeded()
        host.textView.layoutManager?.ensureLayout(for: try XCTUnwrap(host.textView.textContainer))
        let controller = host.windowController(selecting: note)
        let preview = Recorder(frame: .zero, note: note, closure: nil)
        host.textView.markdownView = preview
        UserDefaultsManagement.splitViewMode = true
        controller.startSplitScrollSync()
        defer { controller.stopSplitScrollSync() }
        try await Task.sleep(nanoseconds: 120_000_000)

        let clip = host.scrollView.contentView
        let document = try XCTUnwrap(host.scrollView.documentView)
        let maxOffset = document.bounds.height - host.scrollView.contentSize.height
        XCTAssertGreaterThan(maxOffset, 1000)
        preview.calls.removeAll()
        // Two scrolls inside one 50ms window, the second reaching the end.
        clip.setBoundsOrigin(NSPoint(x: 0, y: 200))
        clip.setBoundsOrigin(NSPoint(x: 0, y: maxOffset))
        XCTAssertEqual(preview.calls.count, 1, "the first scroll moves the preview at once")
        try await Task.sleep(nanoseconds: 200_000_000)

        let last = try XCTUnwrap(preview.calls.last)
        let end = try XCTUnwrap(last.end)
        XCTAssertEqual(preview.calls.count, 2, "and the last one follows when the window closes")
        XCTAssertEqual(end.pull, 1, "the editor is at its end")
        XCTAssertEqual(last.line, end.line, accuracy: 0.001)
        XCTAssertGreaterThan(last.line, 150)
    }

    @MainActor
    func testTheSplitKeepsTheEditorPaneInsideItsLimits() {
        let previous = UserDefaultsManagement.editorContentSplitPosition
        defer { UserDefaultsManagement.editorContentSplitPosition = previous }
        // First use: half, at most 600pt. A saved ratio: 200pt from either
        // edge and under 1200pt.
        let widths: [[CGFloat]] = [[800, 0, 400], [1600, 0, 600], [1000, 0.3, 300], [1000, 0.05, 200], [1000, 0.95, 800], [3000, 0.9, 1200]]
        for row in widths {
            let (total, ratio, width) = (row[0], row[1], row[2])
            let split = EditorContentSplitView(frame: NSRect(x: 0, y: 0, width: total, height: 400))
            split.autosaveName = nil
            split.addSubview(NSView(frame: NSRect(x: 0, y: 0, width: total / 2, height: 400)))
            split.addSubview(NSView(frame: NSRect(x: total / 2, y: 0, width: total / 2, height: 400)))
            UserDefaultsManagement.editorContentSplitPosition = Double(ratio)
            split.setDisplayMode(.sideBySide, animated: false)
            XCTAssertEqual(split.subviews[0].frame.width, width, accuracy: 1.5, "\(total) wide, ratio \(ratio)")
        }
    }

    /// Hovering an image link shows the Command-key tip.
    @MainActor
    func testHoveringAnImageLinkShowsTheTip() {
        setMode()
        let original = UserDefaultsManagement.imagePreviewTipShowCount
        defer { UserDefaultsManagement.imagePreviewTipShowCount = original }
        UserDefaultsManagement.imagePreviewTipShowCount = 0
        let controller = ViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: controller.view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        let textView = EditTextView(frame: controller.view.bounds)
        textView.viewDelegate = controller
        controller.view.addSubview(textView)
        textView.string = "![](i/a.png)"

        ImagePreviewManager(textView: textView).handleImageLinkHover(at: 5, mousePoint: .zero, allowPreview: false)

        XCTAssertEqual(UserDefaultsManagement.imagePreviewTipShowCount, 1)
        ToastManager.shared.dismissCurrentToast()
    }

    /// A task ticked in the preview is saved to the note while the editor is
    /// off screen. Coming back, the editor must show the tick, or the next
    /// keystroke saves the old buffer over it.
    @MainActor
    func testTaskTickedInPreviewSurvivesTheNextKeystroke() {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let note = makeLoadedNote("tasks.md", body: "- [ ] buy milk")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        XCTAssertEqual(controller.textView.string, "- [ ] buy milk")

        // HandlerCheckbox's path when no editor is in the window.
        note.save(content: NSMutableAttributedString(string: "- [x] buy milk"))
        controller.show(note)

        XCTAssertEqual(controller.textView.string, "- [x] buy milk")
        XCTAssertTrue(controller.textView.storageNote === note, "the refill keeps the buffer's owner (#543)")
        let end = (controller.textView.string as NSString).length
        controller.textView.insertText("!", replacementRange: NSRange(location: end, length: 0))
        XCTAssertEqual(note.content.string, "- [x] buy milk!")
    }

    /// The last note of a folder deleted: the editor lets it go, and the
    /// next keystroke saves nothing into it.
    @MainActor
    func testClearLetsTheRemovedNoteGo() {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let note = makeLoadedNote("gone.md", body: "removed text")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.show(note)
        XCTAssertTrue(EditTextView.note === note)

        controller.textView.clear()

        XCTAssertNil(EditTextView.note)
        XCTAssertNil(controller.textView.storageNote)
        XCTAssertEqual(controller.textView.string, "")
        XCTAssertFalse(controller.textView.isEditable)
        controller.textView.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(note.content.string, "removed text")
    }

    /// The window's Format ends in the same `replaceWholeBuffer`
    /// (`ViewController+Editor`), so its one-undo-step guarantee is checked on a
    /// bare editor.
    @MainActor
    func testReplaceWholeBufferIsOneUndoStepOnTheStoryboardEditor() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        let note = makeLoadedNote("undo-whole.md", body: "#   Title\n\n*   item")
        defer { note.discardPendingSave() }
        EditTextView.note = note
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        editor.allowsUndo = true
        // A text view only has an undo manager inside a window.
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = editor
        defer { window.contentView = nil }
        editor.publishStorage(NSAttributedString(string: "#   Title\n\n*   item"), owner: note)
        let undo = try XCTUnwrap(editor.undoManager)
        undo.groupsByEvent = false
        defer { undo.groupsByEvent = true }
        undo.removeAllActions()

        undo.beginUndoGrouping()
        let end = (editor.string as NSString).length
        editor.insertText(" typed", replacementRange: NSRange(location: end, length: 0))
        undo.endUndoGrouping()
        let typed = "#   Title\n\n*   item typed"
        XCTAssertEqual(editor.string, typed)

        undo.beginUndoGrouping()
        XCTAssertTrue(editor.replaceWholeBuffer(with: "# Title\n\n- item typed", note: note))
        undo.endUndoGrouping()
        XCTAssertEqual(editor.string, "# Title\n\n- item typed")

        undo.undo()
        XCTAssertEqual(editor.string, typed, "one undo gives back the text from before Format")
        editor.saveTextStorageContent(to: note)
        XCTAssertEqual(note.content.string, typed)
        undo.undo()
        XCTAssertEqual(editor.string, "#   Title\n\n*   item", "the next undo reaches the typing, not stale ranges")
    }

    func testScrollSyncLinesSkipTheFrontmatter() {
        let text = "---\ntitle: a\n---\n# Heading\n\nbody"
        let starts = SplitViewMath.lineStarts(of: text)
        XCTAssertEqual(starts, [0, 4, 13, 17, 27, 28])
        let frontmatter = 3
        // The heading is the body's first line.
        XCTAssertEqual(SplitViewMath.bodyLine(atCharacter: 17, lineStarts: starts, frontmatterLines: frontmatter), 1)
        XCTAssertEqual(SplitViewMath.bodyLine(atCharacter: 30, lineStarts: starts, frontmatterLines: frontmatter), 3)
        // Inside the frontmatter clamps to the first body line.
        XCTAssertEqual(SplitViewMath.bodyLine(atCharacter: 5, lineStarts: starts, frontmatterLines: frontmatter), 1)
        // And back: body line 1 is buffer line 3 (0-based).
        let back = SplitViewMath.bufferLine(forPreviewLine: 1.5, frontmatterLines: frontmatter)
        XCTAssertEqual(back.line, 3)
        XCTAssertEqual(back.fraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.bufferLine(forPreviewLine: 3, frontmatterLines: 0).line, 2)
    }

    /// The editor reported a whole line number, so a paragraph that wraps
    /// to many rows, or the one line an image takes, moved the preview in a
    /// single jump. The position inside the line now travels with it, and
    /// the way back lands on the same height.
    @MainActor
    func testAPlaceInsideAWrappedLineSurvivesTheTripToThePreviewAndBack() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        let long = String(repeating: "wrapped words ", count: 120)
        let note = makeLoadedNote("wrap.md", body: "first\n\(long)\nlast")
        defer { note.discardPendingSave() }
        let controller = EditorHost()
        controller.scrollView.frame = NSRect(x: 0, y: 0, width: 420, height: 300)
        controller.show(note)
        controller.scrollView.layoutSubtreeIfNeeded()
        let textView = controller.textView
        let starts = SplitViewMath.lineStarts(of: textView.string)

        let top = try XCTUnwrap(textView.documentY(ofSourceLine: 1, fraction: 0, lineStarts: starts))
        let foot = try XCTUnwrap(textView.documentY(ofSourceLine: 1, fraction: 1, lineStarts: starts))
        XCTAssertGreaterThan(foot - top, 100, "the paragraph wraps to several rows")

        let middle = top + (foot - top) * 0.5
        let place = try XCTUnwrap(textView.sourceLine(atDocumentY: middle, lineStarts: starts))
        XCTAssertEqual(place.line, 1)
        XCTAssertEqual(place.fraction, 0.5, accuracy: 0.01)
        let back = try XCTUnwrap(textView.documentY(ofSourceLine: place.line, fraction: place.fraction, lineStarts: starts))
        XCTAssertEqual(back, middle, accuracy: 0.5)

        XCTAssertEqual(SplitViewMath.previewLine(bufferLine: 1, fraction: 0.5, frontmatterLines: 0), 2.5)
        XCTAssertEqual(SplitViewMath.previewLine(bufferLine: 1, fraction: 0.5, frontmatterLines: 3), 1, "frontmatter is the top of the body")
        XCTAssertEqual(SplitViewMath.previewLine(bufferLine: 4, fraction: 0.25, frontmatterLines: 3), 2.25)
    }

    func testThePreviewIsPulledToItsEndOnlyOverTheEditorsLastScreen() {
        XCTAssertEqual(SplitViewMath.endPull(offset: 0, maxOffset: 3000, viewport: 600), 0)
        XCTAssertEqual(SplitViewMath.endPull(offset: 2400, maxOffset: 3000, viewport: 600), 0)
        XCTAssertEqual(SplitViewMath.endPull(offset: 2700, maxOffset: 3000, viewport: 600), 0.5, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.endPull(offset: 3000, maxOffset: 3000, viewport: 600), 1)
        XCTAssertEqual(SplitViewMath.endPull(offset: 3050, maxOffset: 3000, viewport: 600), 1, "rubber-banding past the end")
        // A note shorter than two screens: the whole scroll is the last screen.
        XCTAssertEqual(SplitViewMath.endPull(offset: 100, maxOffset: 200, viewport: 600), 0.5, accuracy: 0.0001)
        XCTAssertEqual(SplitViewMath.endPull(offset: 0, maxOffset: 0, viewport: 600), 0, "nothing to scroll")
    }
}
