import MiaoYanCore
import XCTest

@testable import MiaoYan

/// Exercises the pure-string ingestion path of `WikilinkIndex.updateNote`,
/// which does not require `Note`/`Storage` bootstrapping. This is what runs
/// during live editing and is the regression surface most worth covering.
@MainActor
final class WikilinkIndexTests: XCTestCase {

    private var index: WikilinkIndex { WikilinkIndex.shared }

    // XCTestCase's setUp/tearDown across Swift 6.1's strict concurrency
    // are awkward: the sync variants are nonisolated (can't touch the
    // @MainActor index), and `super.setUp()` in the async variants flags
    // XCTestCase as non-Sendable. Sidestep both by cleaning the shared
    // index inline at the start of each test instead.
    private func resetIndex() {
        for title in ["A", "B", "C", "D"] {
            // removeNote on a non-existent title is a no-op, so this is
            // safe even on a fresh index.
            index.removeNote(title: title)
        }
    }

    func testUpdateNoteRecordsOutlinks() {
        resetIndex()
        index.updateNote(title: "A", content: "see [[B]] and [[C]]")

        XCTAssertEqual(Set(index.getOutlinks(for: "A")), Set(["B", "C"]))
    }

    func testBacklinksReverseUpdateNote() {
        resetIndex()
        index.updateNote(title: "A", content: "links to [[B]]")
        index.updateNote(title: "C", content: "also links to [[B]]")

        XCTAssertEqual(Set(index.getBacklinks(for: "B")), Set(["A", "C"]))
    }

    func testUpdateNoteReplacesPreviousOutlinks() {
        resetIndex()
        index.updateNote(title: "A", content: "[[B]]")
        index.updateNote(title: "A", content: "[[C]]")

        XCTAssertEqual(index.getOutlinks(for: "A"), ["C"])
        XCTAssertTrue(index.getBacklinks(for: "B").isEmpty, "stale backlink to B should be cleared")
        XCTAssertEqual(index.getBacklinks(for: "C"), ["A"])
    }

    func testRemoveNoteClearsBothDirections() {
        resetIndex()
        index.updateNote(title: "A", content: "[[B]]")
        index.removeNote(title: "A")

        XCTAssertTrue(index.getOutlinks(for: "A").isEmpty)
        XCTAssertTrue(index.getBacklinks(for: "B").isEmpty)
    }

    func testWhitespaceInsideBracketsIsTrimmed() {
        resetIndex()
        index.updateNote(title: "A", content: "[[  B  ]]")

        XCTAssertEqual(index.getOutlinks(for: "A"), ["B"])
    }

    func testEmptyContentYieldsNoLinks() {
        resetIndex()
        index.updateNote(title: "A", content: "no wikilinks here")

        XCTAssertTrue(index.getOutlinks(for: "A").isEmpty)
    }

    func testMultipleOccurrencesOfSameLinkAreDeduped() {
        resetIndex()
        index.updateNote(title: "A", content: "[[B]] then [[B]] then [[B]]")

        XCTAssertEqual(index.getOutlinks(for: "A"), ["B"])
    }

    /// Show Info read backlinks from the listed notes' loaded text, which is
    /// empty for every note not opened yet. The rebuild reads them from disk.
    func testBacklinksComeFromNotesThatWereNeverOpened() async throws {
        resetIndex()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanLinks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "See [[B]] for details.".write(to: dir.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let project = Project(url: dir, label: "links")
        let note = Note(url: dir.appendingPathComponent("A.md"), with: project)
        note.title = "A"
        storage.add(note)
        XCTAssertFalse(note.isContentLoaded)

        index.rebuildFromAllNotes(in: storage)
        for _ in 0..<100 where index.getBacklinks(for: "B").isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertEqual(index.getBacklinks(for: "B"), ["A"])
        resetIndex()
    }

    /// Storage lists only the root's and first-level folders' notes until a
    /// deeper folder is opened, so backlinks from deeper notes were missing.
    /// Trash and attachment folders still do not count.
    func testBacklinksComeFromNotesAtAnyDepth() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanDeepLinks-\(UUID().uuidString)")
        let manager = FileManager.default
        defer { try? manager.removeItem(at: base) }
        let deep = base.appendingPathComponent("Work/2024/Q1", isDirectory: true)
        let trash = base.appendingPathComponent("Trash", isDirectory: true)
        let images = base.appendingPathComponent("Work/i", isDirectory: true)
        for dir in [deep, trash, images] {
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try "# Root".write(to: base.appendingPathComponent("Root.md"), atomically: true, encoding: .utf8)
        try "Back to [[Root]].".write(to: deep.appendingPathComponent("Deep.md"), atomically: true, encoding: .utf8)
        try "Old [[Root]] link.".write(to: trash.appendingPathComponent("Deleted.md"), atomically: true, encoding: .utf8)
        try "Stray [[Root]] link.".write(to: images.appendingPathComponent("Stray.md"), atomically: true, encoding: .utf8)

        let storage = Storage(loadsLibrary: false)
        let root = Project(url: base, isRoot: true)
        _ = storage.add(project: root)
        _ = storage.add(project: Project(url: trash, isTrash: true))
        let rootNote = Note(url: base.appendingPathComponent("Root.md"), with: root)
        rootNote.title = "Root"
        storage.add(rootNote)

        index.rebuildFromAllNotes(in: storage)
        for _ in 0..<100 where index.getBacklinks(for: "Root").isEmpty {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertEqual(index.getBacklinks(for: "Root"), ["Deep"])
        // The backlink and `[[` completion offer "Deep", so a click on it
        // opens it, though storage had not listed its folder; it answered
        // that no note had the title. The stray note stays out.
        let opened = index.notes(titled: "deep", in: storage)
        XCTAssertEqual(opened.map(\.url.lastPathComponent), ["Deep.md"])
        XCTAssertEqual(opened.first?.project.url.standardizedFileURL.path, deep.standardizedFileURL.path)
        XCTAssertTrue(index.notes(titled: "Stray", in: storage).isEmpty)
        index.rebuild(entries: [])
    }

    /// The editor gives `[[`, the title and `]]` different fonts and colours,
    /// so the link is three attribute runs; the preview showed the title once
    /// per run until the whole link was read as one.
    func testPreviewConvertsAHighlightedWikilinkOnce() {
        let content = NSMutableAttributedString(string: "See [[Welcome]].")
        content.addAttribute(.foregroundColor, value: NSColor.gray, range: NSRange(location: 4, length: 2))
        content.addAttribute(.foregroundColor, value: NSColor.systemTeal, range: NSRange(location: 6, length: 7))
        content.addAttribute(.foregroundColor, value: NSColor.gray, range: NSRange(location: 13, length: 2))
        content.addAttribute(.link, value: "miaoyan://goto/Welcome", range: NSRange(location: 6, length: 7))

        let converted = NotesTextProcessor.convertAppLinks(in: content).string

        XCTAssertEqual(converted, "See [Welcome](miaoyan://goto/Welcome).")
    }

    /// A link whose text is `[1]`, a matrix in a formula and a shell test in
    /// indented code all hold `[[`, and each became a link to a note.
    func testDoubleBracketsThatAreNoWikilinkStayAsWritten() {
        let literal = [
            "See [[1]](https://example.com/a).",
            "$$[[1,2],[3,4]]$$",
            "$$\n[[1,2],[3,4]]\n$$",
            "Inline $[[1,2],[3,4]]$ here and $x[[a]]$.",
            "Para\n\n    [[ -f a ]] && echo yes\n",
            "- item\n\n      [[ -f a ]]\n",
        ]
        for text in literal {
            XCTAssertEqual(NotesTextProcessor.convertAppLinks(in: NSMutableAttributedString(string: text)).string, text)
        }
        let styled = NSMutableAttributedString(string: "$$[[a]]$$")
        styled.addAttribute(.link, value: "miaoyan://goto/a", range: NSRange(location: 4, length: 1))
        XCTAssertEqual(NotesTextProcessor.convertAppLinks(in: styled).string, "$$[[a]]$$", "the editor's own mark counts for nothing")

        let links = "\u{1F600} costs $5 [[A]] and $6\n- item\n\n    [[B]]\n\nText\n    [[C]]"
        XCTAssertEqual(
            NotesTextProcessor.convertAppLinks(in: NSMutableAttributedString(string: links)).string,
            "\u{1F600} costs $5 [A](miaoyan://goto/A) and $6\n- item\n\n    [B](miaoyan://goto/B)\n\nText\n    [C](miaoyan://goto/C)")

        resetIndex()
        index.updateNote(title: "Source", content: (literal + [links]).joined(separator: "\n\n"))
        XCTAssertEqual(Set(index.getOutlinks(for: "Source")), ["A", "B", "C"])
    }

    /// `[[Note|shown text]]` links to `Note`; the label was read as part of
    /// the title, so the backlink went to a note called `B|label`.
    func testAliasedWikilinkLinksToItsTarget() {
        resetIndex()
        index.updateNote(title: "A", content: "see [[B|the other note]] and [[C | sea]]")

        XCTAssertEqual(Set(index.getOutlinks(for: "A")), Set(["B", "C"]))
        XCTAssertEqual(index.getBacklinks(for: "B"), ["A"])
    }

    func testWikilinkPartsSplitsAtTheFirstBar() {
        XCTAssertEqual(wikilinkParts("B").target, "B")
        XCTAssertEqual(wikilinkParts("B").label, "B")
        XCTAssertEqual(wikilinkParts("B | shown").target, "B")
        XCTAssertEqual(wikilinkParts("B | shown").label, "shown")
        XCTAssertEqual(wikilinkParts("B|a|b").label, "a|b")
        XCTAssertEqual(wikilinkParts("B|").label, "B")
    }

    /// The preview shows the label and links to the target.
    func testPreviewShowsTheWikilinkLabel() {
        let converted = NotesTextProcessor.convertAppLinks(in: NSMutableAttributedString(string: "See [[My Note|this one]].")).string

        XCTAssertEqual(converted, "See [this one](miaoyan://goto/My%20Note).")
    }

    @MainActor
    func testInfoPopoverShowsFourStatisticsAndOpensClickedBacklink() throws {
        resetIndex()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let noteURL = tempDir.appendingPathComponent("Target Note.md")
        let markdown = "# 妙言与 Swift\n\n第一段写给双链测试。\n\n第二段继续写。"
        try markdown.write(to: noteURL, atomically: true, encoding: .utf8)

        let project = Project(url: tempDir, label: "links", isRoot: true)
        let note = Note(url: noteURL, with: project)
        note.load()

        index.updateNote(title: "Weekly Draft", content: "See [[Target Note]] for details.")
        index.updateNote(title: "Release Checklist", content: "Ref [[Target Note|target]].")

        let popoverVC = ContentViewController()
        popoverVC.note = note
        var openedBacklink: String?
        popoverVC.onSelectBacklink = { openedBacklink = $0 }
        popoverVC.refresh()

        let summary = popoverVC.renderedSummaryForTesting
        XCTAssertEqual(summary.words, "19")
        XCTAssertEqual(summary.paragraphs, "3")
        XCTAssertFalse(summary.chars.isEmpty)
        XCTAssertFalse(summary.readingTime.isEmpty)
        XCTAssertEqual(summary.backlinks, ["Release Checklist", "Weekly Draft"])

        popoverVC.selectBacklink("Weekly Draft")
        XCTAssertEqual(openedBacklink, "Weekly Draft")
    }

    @MainActor
    func testRenamingNoteRewritesLoadedAndUnloadedBacklinksAndUpdatesIndex() async throws {
        resetIndex()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanRenameLinks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let targetURL = tempDir.appendingPathComponent("Old Spec.md")
        let loadedCallerURL = tempDir.appendingPathComponent("Loaded Caller.md")
        let unloadedCallerURL = tempDir.appendingPathComponent("Unloaded Caller.md")

        try "# Old Spec\n\nLinks to [[Design]].".write(to: targetURL, atomically: true, encoding: .utf8)
        try "Read [[Old Spec]] and `[[Old Spec]]`.".write(to: loadedCallerURL, atomically: true, encoding: .utf8)
        try "Alias [[Old Spec|spec doc]] and [[Old Spec#Overview]]\n```\n[[Old Spec]]\n```\n".write(
            to: unloadedCallerURL, atomically: true, encoding: .utf8)
        let pinFlag = Data([1])
        pinFlag.withUnsafeBytes { raw in
            _ = setxattr(unloadedCallerURL.path, "com.tw93.miaoyan.pin", raw.baseAddress, raw.count, 0, 0)
        }

        let storage = Storage(loadsLibrary: false)
        let project = Project(url: tempDir, label: "rename", isRoot: true)

        let target = Note(url: targetURL, with: project)
        target.load()
        storage.add(target)

        let loadedCaller = Note(url: loadedCallerURL, with: project)
        loadedCaller.load()
        storage.add(loadedCaller)

        let unloadedCaller = Note(url: unloadedCallerURL, with: project)
        unloadedCaller.title = "Unloaded Caller"
        storage.add(unloadedCaller)
        XCTAssertFalse(unloadedCaller.isContentLoaded)

        index.updateNote(title: "Old Spec", content: target.content.string)
        index.updateNote(title: "Loaded Caller", content: loadedCaller.content.string)
        index.updateNote(title: "Unloaded Caller", content: "Alias [[Old Spec|spec doc]] and [[Old Spec#Overview]]")

        XCTAssertTrue(target.renameFile(to: "New Spec", in: storage))
        XCTAssertEqual(loadedCaller.content.string, "Read [[New Spec]] and `[[Old Spec]]`.")
        // Notes not loaded are read and rewritten off the main thread.
        let pending = try XCTUnwrap(storage.pendingWikilinkRewrite)
        await pending.value
        let diskUnloaded = try String(contentsOf: unloadedCallerURL, encoding: .utf8)
        XCTAssertEqual(diskUnloaded, "Alias [[New Spec|spec doc]] and [[New Spec#Overview]]\n```\n[[Old Spec]]\n```\n")
        XCTAssertGreaterThan(getxattr(unloadedCallerURL.path, "com.tw93.miaoyan.pin", nil, 0, 0, 0), 0)
        XCTAssertEqual(Set(index.getBacklinks(for: "New Spec")), Set(["Loaded Caller", "Unloaded Caller"]))
        XCTAssertEqual(index.getBacklinks(for: "Old Spec"), [])

        for t in ["Old Spec", "New Spec", "Loaded Caller", "Unloaded Caller", "Design"] {
            index.removeNote(title: t)
        }
    }

    /// A note's links to itself follow its rename: left out, `[[Old#Setup]]`
    /// pointed at a title no note had any more.
    @MainActor
    func testARenamedNotesLinksToItselfFollowIt() throws {
        resetIndex()
        let root = try scratchFolder()
        let url = root.appendingPathComponent("Old Guide.md")
        try "See [[Old Guide#Setup]].\n\n## Setup\n".write(to: url, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let note = Note(url: url, with: Project(url: root, label: "root", isRoot: true))
        note.load()
        storage.add(note)
        index.updateNote(title: "Old Guide", content: note.content.string)

        XCTAssertTrue(note.renameFile(to: "New Guide", in: storage))
        XCTAssertEqual(note.content.string, "See [[New Guide#Setup]].\n\n## Setup\n")
        for t in ["Old Guide", "New Guide"] { index.removeNote(title: t) }
    }

    /// A note open in the editor while another is renamed keeps its undo
    /// history and caret: it used to be reloaded from a rewritten string.
    @MainActor
    func testAnOpenNoteTakesARenameAsOneUndoableEdit() {
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.allowsUndo = true
        let undo = UndoManager()
        undo.groupsByEvent = false
        let holder = UndoHolder(undo)
        editor.delegate = holder
        editor.string = "See [[old spec]] and [[Old Spec|it]].\nTail"
        let caretText = (editor.string as NSString).range(of: "Tail")
        editor.setSelectedRange(NSRange(location: caretText.location, length: 0))

        undo.beginUndoGrouping()
        editor.insertText("x", replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
        undo.endUndoGrouping()

        undo.beginUndoGrouping()
        editor.applyLinkRenameEdits(
            WikilinkEditing.renamedTargetEdits(in: editor.string, from: "Old Spec", to: "New Spec"))
        undo.endUndoGrouping()
        XCTAssertEqual(editor.string, "See [[New Spec]] and [[New Spec|it]].\nTailx")
        XCTAssertEqual(editor.selectedRange().location, (editor.string as NSString).range(of: "Tail").location, "the caret stays on its text")

        undo.undo()
        XCTAssertEqual(editor.string, "See [[old spec]] and [[Old Spec|it]].\nTailx", "one undo takes the rename back")
        undo.undo()
        XCTAssertEqual(editor.string, "See [[old spec]] and [[Old Spec|it]].\nTail", "the typing before it is still undoable")
        withExtendedLifetime(holder) {}
    }

    func testBacklinksMatchCaseInsensitivelyAndStripHeadingAnchors() {
        resetIndex()
        index.updateNote(title: "A", content: "See [[target note#Intro]] for context.")
        index.updateNote(title: "B", content: "And [[TARGET NOTE|alias]].")
        XCTAssertEqual(index.getBacklinks(for: "Target Note"), ["A", "B"])

        index.renameNote(from: "Target Note", to: "target note")
        XCTAssertEqual(index.getBacklinks(for: "target note"), ["A", "B"])

        for t in ["A", "B", "Target Note", "target note"] {
            index.removeNote(title: t)
        }
    }

    /// A caller the rename pass did not rewrite (iCloud had not downloaded
    /// it) still says `[[Old]]`, so its backlink stays with Old until its own
    /// text says otherwise.
    func testARenameMovesOnlyTheRenamedNotesOwnLinks() {
        resetIndex()
        index.updateNote(title: "Caller", content: "See [[Old]].")
        index.updateNote(title: "Old", content: "Points at [[Other]].")
        index.renameNote(from: "Old", to: "New")
        XCTAssertEqual(index.getBacklinks(for: "Old"), ["Caller"])
        XCTAssertEqual(index.getBacklinks(for: "New"), [])
        XCTAssertEqual(index.getBacklinks(for: "Other"), ["New"])
        index.updateNote(title: "Caller", content: "See [[New]].")
        XCTAssertEqual(index.getBacklinks(for: "New"), ["Caller"])
        for t in ["Caller", "Old", "New", "Other"] { index.removeNote(title: t) }
    }

    private func scratchFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanLinkPass-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// A note opened and typed in while the background pass ran took the
    /// pass's text when it finished, and the typing was gone from memory,
    /// then from disk at the next save.
    @MainActor
    func testANoteOpenedDuringTheLinkPassKeepsWhatWasTyped() throws {
        let dir = try scratchFolder()
        let url = dir.appendingPathComponent("Caller.md")
        try "Read [[Old Spec]].".write(to: url, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let note = Note(url: url, with: Project(url: dir, label: "pass", isRoot: true))
        note.load()
        storage.add(note)
        // Opened before the pass wrote it, typed in and saved.
        note.content = NSMutableAttributedString(string: "Read [[Old Spec]]. hello")
        note.save()
        XCTAssertTrue(note.flushPendingSave())

        storage.adoptRewrittenNotes(
            [(url, "Read [[New Spec]].")], from: "Old Spec", to: "New Spec", titleKeys: [], editors: [])
        XCTAssertEqual(note.content.string, "Read [[New Spec]]. hello")
        _ = note.flushPendingSave()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Read [[New Spec]]. hello")
        index.removeNote(title: note.title)
    }

    /// A note open in preview is read-only to the editor, so in-place edits
    /// were all refused and its links stayed on the old title.
    @MainActor
    func testANoteOpenInPreviewIsStillRewritten() throws {
        let dir = try scratchFolder()
        let url = dir.appendingPathComponent("Shown.md")
        try "See [[Old Spec]].".write(to: url, atomically: true, encoding: .utf8)
        let storage = Storage(loadsLibrary: false)
        let note = Note(url: url, with: Project(url: dir, label: "pass", isRoot: true))
        note.load()
        storage.add(note)
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.publishStorage(NSAttributedString(string: note.content.string), owner: note)
        let savedPreview = UserDefaultsManagement.preview
        UserDefaultsManagement.preview = true
        defer { UserDefaultsManagement.preview = savedPreview }
        XCTAssertFalse(editor.isEditable(note: note))

        storage.applyRenamedLinks(to: note, from: "Old Spec", to: "New Spec", titleKeys: [], editors: [editor])
        XCTAssertEqual(note.content.string, "See [[New Spec]].")
        XCTAssertEqual(editor.string, "See [[New Spec]].", "leaving preview saves the buffer, so it holds the new link too")
        _ = note.flushPendingSave()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "See [[New Spec]].")
    }

    /// Quitting right after a rename left the notes the pass had not reached
    /// on the old title; it now waits, up to a cap.
    @MainActor
    func testQuittingWaitsForTheLinkPass() async throws {
        let storage = Storage(loadsLibrary: false)
        storage.pendingWikilinkRewrite = Task { try? await Task.sleep(nanoseconds: 200_000_000) }
        let replied = expectation(description: "quit goes ahead once the pass ends")
        XCTAssertEqual(AppDelegate.terminationReply(storage: storage) { replied.fulfill() }, .terminateLater)
        await fulfillment(of: [replied], timeout: 5)
    }

    /// The index reads links the way a click opens them: `[[C# Notes]]` is the
    /// note "C# Notes" when it exists, and links in code are not links.
    @MainActor
    func testBacklinksResolveHashTitlesAndSkipCode() {
        resetIndex()
        index.rebuild(entries: [
            (title: "C# Notes", text: "body"),
            (title: "C", text: "body"),
            (title: "Reader", text: "[[C# Notes]] and [[C#Intro]]\n```\n[[Fenced]]\n```\n`[[Inline]]`"),
        ])
        XCTAssertEqual(index.getBacklinks(for: "C# Notes"), ["Reader"])
        XCTAssertEqual(index.getBacklinks(for: "C"), ["Reader"])
        XCTAssertEqual(index.getBacklinks(for: "Fenced"), [])
        XCTAssertEqual(index.getBacklinks(for: "Inline"), [])
        for t in ["C# Notes", "C", "Reader"] { index.removeNote(title: t) }
    }

    @MainActor
    func testWikilinkPopupHandlesHardwareArrowFlagsAndAcceptsSelection() throws {
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 480, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false)
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        hostWindow.contentView = editor
        editor.string = "Link [["
        editor.setSelectedRange(NSRange(location: 7, length: 0))

        let popup = WikilinkCompletionPopup { [weak editor] chosen in
            _ = editor?.acceptWikilinkCompletion(chosenTitle: chosen)
        }
        editor.wikilinkPopup = popup
        popup.show(
            items: ["First Note", "Second Note", "Third Note"],
            nearScreenRect: NSRect(x: 140, y: 200, width: 2, height: 18),
            parentWindow: hostWindow)
        defer {
            popup.hide()
            hostWindow.orderOut(nil)
        }

        XCTAssertEqual(popup.selectedTitle, "First Note")

        let downArrow = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [.numericPad, .function],
                timestamp: 0,
                windowNumber: hostWindow.windowNumber,
                context: nil,
                characters: "\u{F701}",
                charactersIgnoringModifiers: "\u{F701}",
                isARepeat: false,
                keyCode: 125))
        XCTAssertTrue(editor.handleWikilinkCompletionKeyDown(downArrow))
        XCTAssertEqual(popup.selectedTitle, "Second Note")

        let returnKey = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: hostWindow.windowNumber,
                context: nil,
                characters: "\r",
                charactersIgnoringModifiers: "\r",
                isARepeat: false,
                keyCode: 36))
        XCTAssertTrue(editor.handleWikilinkCompletionKeyDown(returnKey))
        XCTAssertEqual(editor.string, "Link [[Second Note]]")
    }

    /// Escape did not hold for Chinese or Japanese: composing cleared the
    /// dismissal and the list came back with the word. Nor did anything hide
    /// the list when the title took the focus or a presentation began.
    @MainActor
    func testTheLinkListStaysDismissedThroughCompositionAndLeavesWithTheEditor() throws {
        let previousNote = EditTextView.note
        defer { EditTextView.note = previousNote }
        EditTextView.note = nil
        index.updateNote(title: "\u{8BA1}\u{5212}", content: "")
        defer { index.removeNote(title: "\u{8BA1}\u{5212}") }
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 280))
        let title = NSTextField(frame: NSRect(x: 0, y: 285, width: 200, height: 24))
        content.addSubview(editor)
        content.addSubview(title)
        window.contentView = content
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let none = NSRange(location: NSNotFound, length: 0)
        func open() {
            XCTAssertTrue(window.makeFirstResponder(editor))
            editor.string = ""
            editor.hideWikilinkCompletion(dismissedByUser: false)
            editor.insertText("[[", replacementRange: none)
            XCTAssertTrue(editor.isWikilinkCompletionVisible, "typing [[ opens the list")
        }

        open()
        editor.hideWikilinkCompletion(dismissedByUser: true)
        editor.setMarkedText("ji", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
        XCTAssertFalse(editor.isWikilinkCompletionVisible)
        editor.insertText("\u{8BA1}", replacementRange: none)
        XCTAssertEqual(editor.string, "[[\u{8BA1}")
        XCTAssertFalse(editor.isWikilinkCompletionVisible, "Escape holds for the word composed after it")

        open()
        editor.setMarkedText("ji", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
        XCTAssertFalse(editor.isWikilinkCompletionVisible, "hidden while composing")
        editor.insertText("\u{8BA1}", replacementRange: none)
        XCTAssertTrue(editor.isWikilinkCompletionVisible, "and back with the word when it was not dismissed")

        XCTAssertTrue(window.makeFirstResponder(title))
        XCTAssertFalse(editor.isWikilinkCompletionVisible, "the title took the focus")
        editor.insertText("\u{5212}", replacementRange: none)
        XCTAssertFalse(editor.isWikilinkCompletionVisible, "an edit made without the focus opens nothing")

        open()
        let dir = FileManager.default.temporaryDirectory
        let note = Note(url: dir.appendingPathComponent("present.md"), with: Project(url: dir, label: "test", isRoot: true))
        editor.syncPreviewOwnedBuffer(for: note, previewOnly: true)
        XCTAssertFalse(editor.isWikilinkCompletionVisible, "a presentation covers the editor")

        open()
        editor.removeFromSuperview()
        XCTAssertFalse(editor.isWikilinkCompletionVisible, "the editor left the window")
    }

    @MainActor
    func testRenamingOneDuplicateTitledNoteLeavesWikilinksForRemainingSibling() throws {
        resetIndex()
        let root = try scratchFolder()
        let folderA = root.appendingPathComponent("A", isDirectory: true)
        let folderB = root.appendingPathComponent("B", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

        let urlA = folderA.appendingPathComponent("Weekly.md")
        let urlB = folderB.appendingPathComponent("Weekly.md")
        let callerURL = root.appendingPathComponent("Index.md")
        try "First copy".write(to: urlA, atomically: true, encoding: .utf8)
        try "Second copy".write(to: urlB, atomically: true, encoding: .utf8)
        try "Read [[Weekly]].".write(to: callerURL, atomically: true, encoding: .utf8)

        let storage = Storage(loadsLibrary: false)
        let projRoot = Project(url: root, label: "root", isRoot: true)
        let projA = Project(url: folderA, label: "A", isRoot: false)
        let projB = Project(url: folderB, label: "B", isRoot: false)
        let noteA = Note(url: urlA, with: projA)
        let noteB = Note(url: urlB, with: projB)
        let caller = Note(url: callerURL, with: projRoot)
        noteA.load()
        noteB.load()
        caller.load()
        storage.add(noteA)
        storage.add(noteB)
        storage.add(caller)

        index.updateNote(title: "Weekly", content: "Second copy")
        index.updateNote(title: "Index", content: "Read [[Weekly]].")

        XCTAssertTrue(noteA.renameFile(to: "Archived Weekly", in: storage))
        XCTAssertEqual(caller.content.string, "Read [[Weekly]].", "sibling still owns Weekly so links stay")
        XCTAssertEqual(index.getBacklinks(for: "Weekly"), ["Index"])
        for t in ["Weekly", "Archived Weekly", "Index"] { index.removeNote(title: t) }
    }

    /// A file of the old title that no list holds is not the link's target,
    /// as a click opens only listed notes: the pass from disk rewrites the
    /// unloaded callers as the loaded ones were, instead of stopping there.
    func testAnUnlistedFileOfTheOldTitleDoesNotStopTheDiskPass() throws {
        let root = try scratchFolder()
        let other = root.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let callerURL = root.appendingPathComponent("Index.md")
        try "Read [[Weekly]].".write(to: callerURL, atomically: true, encoding: .utf8)
        try "Stray copy".write(to: other.appendingPathComponent("Weekly.md"), atomically: true, encoding: .utf8)

        let scan = Storage.UnloadedWikilinkScan(
            listedURLs: [], roots: [root], trashPaths: [], extensions: ["md"], seen: [])
        let outcome = Storage.rewriteUnloadedWikilinks(scan, from: "Weekly", to: "Archived Weekly")
        XCTAssertEqual(outcome.rewritten.map(\.1), ["Read [[Archived Weekly]]."])
        XCTAssertEqual(try String(contentsOf: callerURL, encoding: .utf8), "Read [[Archived Weekly]].")
    }

    /// A caller iCloud has downloaded but not brought up to date keeps its
    /// file: the pass rewrote the stale copy and wrote it over the newer text.
    func testTheDiskPassLeavesACopyICloudHasNotUpdated() throws {
        let root = try scratchFolder()
        let staleURL = root.appendingPathComponent("Stale.md")
        let currentURL = root.appendingPathComponent("Current.md")
        try "Old [[Weekly]].".write(to: staleURL, atomically: true, encoding: .utf8)
        try "Read [[Weekly]].".write(to: currentURL, atomically: true, encoding: .utf8)

        let scan = Storage.UnloadedWikilinkScan(
            listedURLs: [], roots: [root], trashPaths: [], extensions: ["md"], seen: [])
        let outcome = Storage.rewriteUnloadedWikilinks(
            scan, from: "Weekly", to: "Archived Weekly",
            cloudStatus: { $0.lastPathComponent == "Stale.md" ? .downloaded : .current })
        XCTAssertEqual(outcome.rewritten.map(\.1), ["Read [[Archived Weekly]]."])
        XCTAssertEqual(try String(contentsOf: staleURL, encoding: .utf8), "Old [[Weekly]].")
    }

    @MainActor
    func testLinkedFolderWalkHeadingScrollAndExternalHandoffGuard() throws {
        let root = try scratchFolder()
        let outside = try scratchFolder()
        let outsideNote = outside.appendingPathComponent("LinkedRef.md")
        try "See [[Main Spec]].".write(to: outsideNote, atomically: true, encoding: .utf8)
        let linkURL = root.appendingPathComponent("LinkedFolder")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: outside)

        let found = Storage.walkLibraryNoteURLs(
            roots: [root], trashPaths: [], allowedExtensions: ["md"])
        XCTAssertEqual(found.map { $0.deletingPathExtension().lastPathComponent }, ["LinkedRef"])

        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        let md = "Intro mentions Setup first.\n\n## Setup\n\nDetails."
        let noteURL = root.appendingPathComponent("Main Spec.md")
        try md.write(to: noteURL, atomically: true, encoding: .utf8)
        let libProj = Project(url: root, label: "lib", isRoot: true)
        let libNote = Note(url: noteURL, with: libProj)
        libNote.load()
        editor.publishStorage(NSAttributedString(string: md), owner: libNote)
        editor.scrollToMarkdownHeading("setup", in: libNote)
        let headingLoc = (md as NSString).range(of: "## Setup").location + 3
        XCTAssertEqual(editor.selectedRange().location, headingLoc)
        XCTAssertEqual(editor.currentBodyLine(in: libNote), 3)

        XCTAssertNotNil(MacHandoffCoordinator.shared.makeActivity(for: libNote, storageRoot: root, bodyLine: 3, isEditing: true))
        let extProj = Project(url: outside, label: "ext", isExternal: true)
        let extNote = Note(url: outsideNote, with: extProj)
        XCTAssertNil(MacHandoffCoordinator.shared.makeActivity(for: extNote, storageRoot: root))
    }

    @MainActor
    func testWhenHoldingResolvesInStandalonePreviewAndSlashTitlesKeepFullPath() throws {
        let root = try scratchFolder()
        let noteURL = root.appendingPathComponent("S3 : R2.md")
        try "Body".write(to: noteURL, atomically: true, encoding: .utf8)
        let proj = Project(url: root, label: "lib", isRoot: true)
        let note = Note(url: noteURL, with: proj)
        note.load()
        XCTAssertEqual(note.title, "S3 / R2")

        let editor = EditTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 240))
        let savedPreview = UserDefaultsManagement.preview
        let savedSplit = UserDefaultsManagement.splitViewMode
        let savedNote = EditTextView.note
        UserDefaultsManagement.preview = true
        UserDefaultsManagement.splitViewMode = false
        EditTextView.note = note
        defer {
            UserDefaultsManagement.preview = savedPreview
            UserDefaultsManagement.splitViewMode = savedSplit
            EditTextView.note = savedNote
        }

        XCTAssertNil(editor.storageNote)
        var didRun = false
        editor.whenHolding(note) { didRun = true }
        XCTAssertTrue(didRun, "whenHolding must resolve immediately for the note shown in standalone preview")

        let rawTarget = "S3 / R2#Setup"
        let encoded = try XCTUnwrap(rawTarget.addingPercentEncoding(withAllowedCharacters: AppDelegate.gotoAllowedCharacters))
        let gotoURL = try XCTUnwrap(URL(string: "miaoyan://goto/\(encoded)"))
        let decodedPath = gotoURL.path.hasPrefix("/") ? String(gotoURL.path.dropFirst()) : gotoURL.path
        XCTAssertEqual(decodedPath, rawTarget)

        let plusTarget = "C++ Notes"
        let plusEncoded = try XCTUnwrap(plusTarget.addingPercentEncoding(withAllowedCharacters: AppDelegate.gotoAllowedCharacters))
        XCTAssertTrue(plusEncoded.contains("%2B"), plusEncoded)
        let plusURL = try XCTUnwrap(URL(string: "miaoyan://goto/\(plusEncoded)"))
        let plusDecoded = plusURL.path.hasPrefix("/") ? String(plusURL.path.dropFirst()) : plusURL.path
        XCTAssertEqual(plusDecoded, plusTarget)
    }

    @MainActor
    func testMoveKeepsTitleAndIndexHandlesUnexpandedSiblingsAndFolderRelocation() async throws {
        resetIndex()
        let root = try scratchFolder()
        defer {
            for title in ["Plan", "Weekly", "Caller", "Archived Weekly"] {
                index.removeNote(title: title)
            }
        }
        let folderA = root.appendingPathComponent("A", isDirectory: true)
        let folderB = root.appendingPathComponent("B/Deep", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

        let planURL = folderA.appendingPathComponent("Plan.md")
        let deepSiblingURL = folderB.appendingPathComponent("Weekly.md")
        let draftURL = folderA.appendingPathComponent("Weekly.md")
        let callerURL = folderA.appendingPathComponent("Caller.md")
        try "Plan body".write(to: planURL, atomically: true, encoding: .utf8)
        try "Deep weekly".write(to: deepSiblingURL, atomically: true, encoding: .utf8)
        try "Draft weekly".write(to: draftURL, atomically: true, encoding: .utf8)
        try "See [[Weekly]] and [[Plan]].".write(to: callerURL, atomically: true, encoding: .utf8)

        let storage = Storage(loadsLibrary: false)
        let rootProject = Project(url: root, label: "root", isRoot: true, isDefault: true)
        let projectA = Project(url: folderA, label: "A", parent: rootProject)
        let projectB = Project(url: root.appendingPathComponent("B", isDirectory: true), label: "B", parent: rootProject)
        _ = storage.add(project: rootProject)
        _ = storage.add(project: projectA)
        _ = storage.add(project: projectB)

        let planNote = Note(url: planURL, with: projectA)
        planNote.load()
        let draftNote = Note(url: draftURL, with: projectA)
        draftNote.load()
        let callerNote = Note(url: callerURL, with: projectA)
        callerNote.load()
        storage.add(planNote)
        storage.add(draftNote)
        storage.add(callerNote)

        index.rebuildFromAllNotes(in: storage)
        await index.waitForRebuild()

        // Unexpanded B/Deep/Weekly.md still owns "Weekly", so renaming A/Weekly.md must not hijack [[Weekly]].
        XCTAssertFalse(storage.rewriteIncomingWikilinks(from: "Weekly", to: "Archived Weekly", excluding: draftURL))
        XCTAssertEqual(callerNote.content.string, "See [[Weekly]] and [[Plan]].")

        // Moving Plan.md + invalidateCache() preserves its title so [[Plan]] still resolves.
        planNote.move(toProject: projectB)
        planNote.invalidateCache()
        XCTAssertEqual(planNote.title, "Plan")
        XCTAssertEqual(index.notes(titled: "Plan", in: storage).first?.url.standardizedFileURL, planNote.url.standardizedFileURL)

        // Relocating folder B -> RenamedB updates indexed deep URLs so [[Weekly]] opens from RenamedB/Deep/Weekly.md.
        try? FileManager.default.removeItem(at: draftURL)
        storage.noteList.removeAll { $0 === draftNote }
        index.removeNote(title: "Weekly", url: draftURL)
        let renamedB = root.appendingPathComponent("RenamedB", isDirectory: true)
        try FileManager.default.moveItem(at: projectB.url, to: renamedB)
        storage.relocateFolder(projectB, to: renamedB)
        let resolvedDeep = index.notes(titled: "Weekly", in: storage)
        XCTAssertEqual(resolvedDeep.count, 1)
        XCTAssertTrue(resolvedDeep.first?.url.path.contains("/RenamedB/Deep/Weekly.md") == true)
    }

    /// Indexing a note iCloud keeps only online by its text downloaded the
    /// whole evicted library at every launch.
    @MainActor
    func testANoteKeptOnlineIsIndexedByTitleOnly() async throws {
        let root = try scratchFolder()
        for name in ["Online", "Local", "Unlisted online"] {
            try "See [[Target \(name)]].".write(to: root.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
        }
        let storage = Storage(loadsLibrary: false)
        let project = Project(url: root, label: "root", isRoot: true, isDefault: true)
        _ = storage.add(project: project)
        for name in ["Online", "Local"] { storage.add(Note(url: root.appendingPathComponent("\(name).md"), with: project)) }
        defer { for title in ["Online", "Local", "Unlisted online"] { index.removeNote(title: title) } }

        index.rebuildFromAllNotes(in: storage, isOnlineOnly: { $0.lastPathComponent.contains("nline") })
        await index.waitForRebuild()

        XCTAssertEqual(index.getBacklinks(for: "Target Local"), ["Local"])
        XCTAssertEqual(index.getBacklinks(for: "Target Online"), [])
        XCTAssertEqual(index.getBacklinks(for: "Target Unlisted online"), [])
        XCTAssertTrue(index.indexedTitleKeys.isSuperset(of: ["online", "local", "unlisted online"]))
    }

    /// A new title resolved every note's links again for each note of a
    /// batch; an arrival renamed or saved before it was read is kept right.
    @MainActor
    func testABatchOfArrivalsRebuildsOnceAndFollowsChanges() async throws {
        let root = try scratchFolder()
        let urls = try (1...20).map { number in
            let url = root.appendingPathComponent("Arrival \(number).md")
            try "See [[Arrival \(number + 1)#Part]].".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        _ = index.indexedTitleKeys
        let before = index.derivedRebuilds
        for (offset, url) in urls.enumerated() { index.noteArrived(title: "Arrival \(offset + 1)", url: url) }
        let moved = root.appendingPathComponent("Moved.md")
        try FileManager.default.moveItem(at: urls[0], to: moved)
        index.relocate(from: urls[0], to: moved, newTitle: "Moved")
        index.updateNote(title: "Arrival 2", content: "See [[Typed]].", url: urls[1])
        index.removeNote(title: "Arrival 3", url: urls[2])
        await index.waitForArrivals()
        defer { for title in ["Moved"] + (1...20).map({ "Arrival \($0)" }) { index.removeNote(title: title) } }

        XCTAssertEqual(index.getBacklinks(for: "Arrival 2"), ["Moved"])
        XCTAssertEqual(index.getBacklinks(for: "Typed"), ["Arrival 2"])
        XCTAssertEqual(index.getBacklinks(for: "Arrival 3"), [])
        XCTAssertEqual(index.getBacklinks(for: "Arrival 4"), [], "a removed note links to nothing")
        XCTAssertEqual(index.getBacklinks(for: "Arrival 20"), ["Arrival 19"])
        XCTAssertEqual(index.derivedRebuilds - before, 1)
    }

    /// A file that cannot be read now, as one iCloud took offline, lost the
    /// links it was read with.
    @MainActor
    func testAnArrivalThatCannotBeReadKeepsItsLinks() async throws {
        let url = try scratchFolder().appendingPathComponent("Evicted.md")
        index.updateNote(title: "Evicted", content: "See [[Kept target]].", url: url)
        defer { index.removeNote(title: "Evicted", url: url) }
        index.noteArrived(title: "Evicted", url: url)
        await index.waitForArrivals()
        XCTAssertEqual(index.getBacklinks(for: "Kept target"), ["Evicted"])
    }

    /// The launch index is walked off the main thread; what changed meanwhile
    /// was replaced by what the walk had seen.
    @MainActor
    func testChangesDuringARebuildAreKept() async throws {
        let root = try scratchFolder()
        for name in ["Edited", "Gone"] {
            try "See [[Old target]].".write(to: root.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
        }
        let storage = Storage(loadsLibrary: false)
        _ = storage.add(project: Project(url: root, label: "root", isRoot: true, isDefault: true))
        index.rebuildFromAllNotes(in: storage)
        await index.waitForRebuild()
        XCTAssertEqual(index.getBacklinks(for: "Old target"), ["Edited", "Gone"])

        index.rebuildFromAllNotes(in: storage)
        let late = root.deletingLastPathComponent().appendingPathComponent("Late \(UUID().uuidString).md")
        index.updateNote(title: "Late", content: "See [[New target]].", url: late)
        index.updateNote(title: "Edited", content: "See [[New target]].", url: root.appendingPathComponent("Edited.md"))
        index.removeNote(title: "Gone", url: root.appendingPathComponent("Gone.md"))
        await index.waitForRebuild()
        defer { for title in ["Late", "Edited"] { index.removeNote(title: title) } }
        XCTAssertEqual(index.getBacklinks(for: "New target"), ["Edited", "Late"])
        XCTAssertEqual(index.getBacklinks(for: "Old target"), [])
    }

    /// The folder watcher reports a new note while the walk is reading it: its
    /// links, still to be read for the report, hid the ones the walk had read.
    @MainActor
    func testAnArrivalStillUnreadKeepsTheLinksARebuildRead() async throws {
        let root = try scratchFolder()
        let note = root.appendingPathComponent("Reported.md")
        try "See [[Walked target]].".write(to: note, atomically: true, encoding: .utf8)
        // Read in the same batch, it holds that batch back past the walk.
        let slow = root.deletingLastPathComponent().appendingPathComponent("Slow \(UUID().uuidString).md")
        try String(repeating: "Plain words and [[Slow target]].\n", count: 200_000).write(to: slow, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: slow) }
        let storage = Storage(loadsLibrary: false)
        _ = storage.add(project: Project(url: root, label: "root", isRoot: true, isDefault: true))

        index.rebuildFromAllNotes(in: storage)
        index.noteArrived(title: "Reported", url: note)
        index.noteArrived(title: "Slow", url: slow)
        await index.waitForRebuild()
        XCTAssertEqual(index.getBacklinks(for: "Walked target"), ["Reported"])
        await index.waitForArrivals()
        XCTAssertEqual(index.getBacklinks(for: "Walked target"), ["Reported"])
        index.removeNote(title: "Reported", url: note)
        index.removeNote(title: "Slow", url: slow)
    }

    /// A note written without being opened (Command-N in a folder not on
    /// screen) is not resident, so a later rename's disk pass still rewrites
    /// its links; it stayed in the set and kept the old title on disk.
    @MainActor
    func testANoteSavedWithoutOpeningStaysOutOfTheResidentSet() throws {
        let root = try scratchFolder()
        let project = Project(url: root, label: "root", isRoot: true, isDefault: true)
        let note = Note(name: "Unopened", project: project, type: .markdown)
        note.content = NSMutableAttributedString(string: "See [[A]].")
        note.save(globalStorage: false)
        XCTAssertFalse(note.isContentLoaded, "written, never opened")
        XCTAssertFalse(note.sharedStorage.residentNotePaths.contains(note.url.resolvingSymlinksInPath().path))
        note.ensureContentLoaded()
        XCTAssertTrue(note.sharedStorage.residentNotePaths.contains(note.url.resolvingSymlinksInPath().path), "opened, it is resident")
    }

    @MainActor
    func testResidentNoteIsSkippedByDiskPassAndRemotePreWriteKeepsConflictGuard() throws {
        let root = try scratchFolder()
        let openURL = root.appendingPathComponent("Open.md")
        try "Hello [[Old]].".write(to: openURL, atomically: true, encoding: .utf8)
        let resident = Storage.ResidentPathSet([openURL.resolvingSymlinksInPath().path])
        let scan = Storage.UnloadedWikilinkScan(
            listedURLs: [openURL], roots: [root], trashPaths: [], extensions: ["md"], seen: [], residentPaths: resident)
        let outcome = Storage.rewriteUnloadedWikilinks(scan, from: "Old", to: "New")
        XCTAssertTrue(outcome.rewritten.isEmpty, "a note opened in memory must not be rewritten from disk behind its back")
        XCTAssertEqual(try String(contentsOf: openURL, encoding: .utf8), "Hello [[Old]].")
    }

    /// Clicking a wikilink or `miaoyan://goto/<title>` in the storyboard window
    /// switches folders and must land on the target note, not row 0 (#593).
    @MainActor
    func testCrossFolderGotoKeepsTargetSelectedInStoryboardWindow() async throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let appDelegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let rootProject = try XCTUnwrap(vc.storage.getRootProject())

        let suffix = UUID().uuidString.prefix(8)
        let folderAName = "CrossA-\(suffix)"
        let folderBName = "CrossB-\(suffix)"
        let folderAURL = rootProject.url.appendingPathComponent(folderAName, isDirectory: true)
        let folderBURL = rootProject.url.appendingPathComponent(folderBName, isDirectory: true)
        try FileManager.default.createDirectory(at: folderAURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderBURL, withIntermediateDirectories: true)

        let sourceTitle = "SourceA-\(suffix)"
        let source2Title = "SourceA2-\(suffix)"
        let firstTitle = "AFirstB-\(suffix)"
        let middleTitle = "BMiddleB-\(suffix)"
        let targetTitle = "ZTargetB-\(suffix)"

        try "Link to [[\(targetTitle)]]".write(
            to: folderAURL.appendingPathComponent("\(sourceTitle).md"), atomically: true, encoding: .utf8)
        try "Link to [[\(targetTitle)]]".write(
            to: folderAURL.appendingPathComponent("\(source2Title).md"), atomically: true, encoding: .utf8)
        try "first body".write(
            to: folderBURL.appendingPathComponent("\(firstTitle).md"), atomically: true, encoding: .utf8)
        try "middle body".write(
            to: folderBURL.appendingPathComponent("\(middleTitle).md"), atomically: true, encoding: .utf8)
        try "target body".write(
            to: folderBURL.appendingPathComponent("\(targetTitle).md"), atomically: true, encoding: .utf8)

        let projectA = Project(url: folderAURL, label: folderAName, parent: rootProject)
        let projectB = Project(url: folderBURL, label: folderBName, parent: rootProject)
        _ = vc.storage.add(project: projectA)
        _ = vc.storage.add(project: projectB)
        vc.storage.loadMissingNotes(for: projectA)
        vc.storage.loadMissingNotes(for: projectB)
        vc.storageOutlineView.reloadSidebar()
        AppEnvironment.current.wikilinkIndex.rebuildFromAllNotes(in: vc.storage)

        let previousSort = UserDefaultsManagement.sort
        let previousDirection = UserDefaultsManagement.sortDirection
        let previousLastSelected = UserDefaultsManagement.lastSelectedURL
        let previousLastProject = UserDefaultsManagement.lastProjectPath
        UserDefaultsManagement.sort = .title
        UserDefaultsManagement.sortDirection = false

        defer {
            UserDefaultsManagement.sort = previousSort
            UserDefaultsManagement.sortDirection = previousDirection
            UserDefaultsManagement.lastSelectedURL = previousLastSelected
            UserDefaultsManagement.lastProjectPath = previousLastProject
            vc.storage.removeBy(project: projectA)
            vc.storage.removeBy(project: projectB)
            try? FileManager.default.removeItem(at: folderAURL)
            try? FileManager.default.removeItem(at: folderBURL)
            vc.storageOutlineView.reloadSidebar()
            AppEnvironment.current.wikilinkIndex.rebuildFromAllNotes(in: vc.storage)
        }

        let source2URL = folderAURL.appendingPathComponent("\(source2Title).md").resolvingSymlinksInPath()
        let targetURL = folderBURL.appendingPathComponent("\(targetTitle).md").resolvingSymlinksInPath()

        // Start in Folder A on the second note (row 1), then jump to Folder B's third note (row 2).
        let source2 = try XCTUnwrap(vc.storage.getBy(url: source2URL))
        appDelegate.openLibraryNote(source2, in: vc)
        try await Task.sleep(nanoseconds: 350_000_000)

        appDelegate.openGotoTarget(targetTitle)
        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(
            vc.notesTableView.getSelectedNote()?.url.resolvingSymlinksInPath(),
            targetURL,
            "cross-folder goto from Folder A must keep Target selected instead of jumping back to row 0"
        )
        XCTAssertEqual(
            EditTextView.note?.url.resolvingSymlinksInPath(),
            targetURL,
            "editor must stay on Target after cross-folder goto"
        )

        // Jump back from Folder B to Folder A's second note (row 1).
        appDelegate.openGotoTarget(source2Title)
        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(
            vc.notesTableView.getSelectedNote()?.url.resolvingSymlinksInPath(),
            source2URL,
            "cross-folder goto from Folder B back to Folder A must keep Source2 selected"
        )
        XCTAssertEqual(
            EditTextView.note?.url.resolvingSymlinksInPath(),
            source2URL
        )

        // Jump from All Notes to Folder B's third note (row 2).
        if let allRow = vc.storageOutlineView.rowForSidebarSelection(type: .All, projectURL: nil, name: nil) {
            vc.storageOutlineView.selectRowIndexes([allRow], byExtendingSelection: false)
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        appDelegate.openGotoTarget(targetTitle)
        try await Task.sleep(nanoseconds: 450_000_000)

        XCTAssertEqual(
            vc.notesTableView.getSelectedNote()?.url.resolvingSymlinksInPath(),
            targetURL,
            "cross-folder goto from All Notes must keep Target selected"
        )
        XCTAssertEqual(
            EditTextView.note?.url.resolvingSymlinksInPath(),
            targetURL
        )
    }

    /// `[Other](Other.md)`, as GitHub and Obsidian write a link to another
    /// note, did nothing in the preview.
    @MainActor
    func testARelativeLinkInThePreviewOpensTheNoteItNames() async throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let root = try XCTUnwrap(vc.storage.getRootProject())
        let suffix = UUID().uuidString.prefix(8)
        let folderA = root.url.appendingPathComponent("RelA-\(suffix)", isDirectory: true)
        let folderB = root.url.appendingPathComponent("Rel B-\(suffix)", isDirectory: true)
        for folder in [folderA, folderB] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let source = "[near](Near.md) [far](<../Rel B-\(suffix)/\u{8FDC}.md#part-two>) [gone](Gone.md) [file](gone.csv)"
        try source.write(to: folderA.appendingPathComponent("Source.md"), atomically: true, encoding: .utf8)
        try "near".write(to: folderA.appendingPathComponent("Near.md"), atomically: true, encoding: .utf8)
        try "far\n\n## Part Two".write(to: folderB.appendingPathComponent("\u{8FDC}.md"), atomically: true, encoding: .utf8)
        let project = Project(url: folderA, label: folderA.lastPathComponent, parent: root)
        _ = vc.storage.add(project: project)
        vc.storage.loadMissingNotes(for: project)
        let showFailure = Note.showFailure
        let lastSelected = UserDefaultsManagement.lastSelectedURL
        let lastProject = UserDefaultsManagement.lastProjectPath
        defer {
            Note.showFailure = showFailure
            UserDefaultsManagement.lastSelectedURL = lastSelected
            UserDefaultsManagement.lastProjectPath = lastProject
            for project in vc.storage.getProjects() where project.url.lastPathComponent.hasSuffix(suffix) { vc.storage.removeBy(project: project) }
            for folder in [folderA, folderB] { try? FileManager.default.removeItem(at: folder) }
            vc.storageOutlineView.reloadSidebar()
        }
        var reported: [String] = []
        Note.showFailure = {
            reported.append($0)
            return true
        }

        let note = try XCTUnwrap(vc.storage.getBy(url: folderA.appendingPathComponent("Source.md")))
        let preview = MPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), note: note, closure: nil)
        let window = PdfExportController.makeOffscreenWindow(contentRect: preview.frame)
        window.contentView = preview
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func wait(_ what: String, _ done: () async -> Bool) async throws {
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                if await done() { return }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTFail("timed out: \(what)")
        }
        func click(_ index: Int) async throws {
            _ = try await preview.evaluateJavaScript("document.querySelectorAll('#write a')[\(index)].click(); true")
        }
        try await wait("the page") {
            (try? await preview.evaluateJavaScript("document.readyState === 'complete' && document.querySelectorAll('#write a').length === 4")) as? Bool == true
        }

        try await click(0)
        try await wait("the note beside it") { EditTextView.note?.url.lastPathComponent == "Near.md" }
        try await click(1)
        try await wait("the note in a folder not listed yet") { EditTextView.note?.url.lastPathComponent == "\u{8FDC}.md" }
        XCTAssertEqual(EditTextView.note?.project.url.lastPathComponent, folderB.lastPathComponent, "listed in its own folder")
        XCTAssertEqual(reported, [])
        try await click(2)
        try await wait("a missing note is reported") { reported == [I18n.str("No note has this title")] }
        try await click(3)
        try await wait("a missing file is reported") { reported.last == I18n.str("Folder or file no longer exists") }
    }

    @MainActor
    func testARelativeLinkStaysInTheLibrary() throws {
        let base = try scratchFolder()
        let library = base.appendingPathComponent("Library", isDirectory: true)
        let folder = library.appendingPathComponent("Work", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in [folder.appendingPathComponent("a b.csv"), library.appendingPathComponent("Top.md"), base.appendingPathComponent("Secret.md")] {
            try Data("x".utf8).write(to: file)
        }
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("leak.md"), withDestinationURL: base.appendingPathComponent("Secret.md"))
        func target(_ link: String, roots: [URL]) -> String? {
            HtmlManager.relativeLinkTarget(HtmlManager.relativeLinkParts(link).path, noteFolder: folder, roots: roots)?.lastPathComponent
        }
        XCTAssertEqual(target("a%20b.csv", roots: []), "a b.csv")
        XCTAssertEqual(target("./a%20b.csv?raw=1#row", roots: []), "a b.csv")
        XCTAssertEqual(target("../Top.md#one", roots: [library]), "Top.md")
        XCTAssertNil(target("../Top.md", roots: []), "a file opened on its own reaches its folder only")
        for link in ["../../Secret.md", "%2e%2e/%2E%2E/Secret.md", "..%2F..%2FSecret.md", "leak.md", "/etc/hosts", "Gone.md", "", "a%00.md"] {
            XCTAssertNil(target(link, roots: [library]), link)
        }
        XCTAssertNil(target("../../Secret.md", roots: [library, URL(fileURLWithPath: "/usr")]), "a root the note is not in counts for nothing")
        XCTAssertEqual(HtmlManager.relativeLinkParts("b.md#%E4%B8%80").heading, "\u{4E00}")
        let address = try XCTUnwrap(URL(string: "miaoyan://attachment/?link=..%2Fa%2520b.md%23c"))
        XCTAssertEqual(HtmlManager.relativeLink(in: address), "../a%20b.md#c")
        XCTAssertNil(HtmlManager.relativeLink(in: try XCTUnwrap(URL(string: "https://x.example/?link=a.md"))))
    }
}

private final class UndoHolder: NSObject, NSTextViewDelegate {
    let manager: UndoManager
    init(_ manager: UndoManager) { self.manager = manager }
    func undoManager(for view: NSTextView) -> UndoManager? { manager }
}
