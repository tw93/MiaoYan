import Carbon.HIToolbox
import WebKit
import XCTest

@testable import MiaoYan

/// Keys that move between the search field, the note list and the text in the
/// storyboard window, run against the window the test host opens.
final class MainWindowKeysTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MiaoYanKeys-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    /// The window with three made-up notes listed, the first one selected and
    /// in the editor; everything is put back afterwards.
    @MainActor
    private func withListedNotes(_ body: (ViewController, NSWindow) throws -> Void) throws {
        let vc = try XCTUnwrap(ViewController.shared(), "the test host opened no storyboard window")
        let window = try XCTUnwrap(vc.view.window)
        let table = try XCTUnwrap(vc.notesTableView)
        let previousNote = EditTextView.note
        let previousList = table.noteList
        let previousPreview = vc.sessionPreviewMode
        let previousPresentation = vc.sessionPresentationMode
        let previousSplit = vc.sessionSplitMode
        defer {
            vc.sessionPreviewMode = previousPreview
            vc.sessionPresentationMode = previousPresentation
            vc.sessionSplitMode = previousSplit
            vc.search.stringValue = ""
            table.suppressTableFill = true
            table.noteList = previousList
            table.reloadData()
            settle()
            table.suppressTableFill = false
            EditTextView.note = previousNote
            vc.editArea.publishStorage(NSAttributedString(), owner: nil)
            window.makeFirstResponder(nil)
        }
        vc.sessionPreviewMode = false
        vc.sessionPresentationMode = false
        vc.sessionSplitMode = false
        let project = Project(url: tempDir, label: "keys", isRoot: true)
        let notes = try ["one", "two", "three"].map { name in
            let url = tempDir.appendingPathComponent("\(name).md")
            try "text of \(name)".write(to: url, atomically: true, encoding: .utf8)
            let note = Note(url: url, with: project)
            note.load()
            return note
        }
        table.noteList = notes
        table.reloadData()
        table.selectRowIndexes([0], byExtendingSelection: false)
        EditTextView.note = notes[0]
        vc.editArea.publishStorage(notes[0].content, owner: notes[0])
        settle()
        try body(vc, window)
    }

    @MainActor
    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    /// Down, Left and Return reach the search field's delegate as these
    /// commands. Returns what the field answered.
    @MainActor
    @discardableResult
    private func command(_ selector: Selector, in search: SearchTextField) throws -> Bool {
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        return search.control(search, textView: editor, doCommandBy: selector)
    }

    @MainActor
    private func key(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)))
    }

    /// In a preview or a presentation the editor has no width; Right Arrow in
    /// the list and Return in the search field focused it all the same, and
    /// the next keys edited the note.
    @MainActor
    func testTheHiddenEditorNeverTakesTheFocusInAPreview() throws {
        try withListedNotes { vc, window in
            let note = try XCTUnwrap(EditTextView.note)
            let preview = vc.editArea.markdownView ?? MPreviewView(frame: .zero, note: note, closure: {})
            vc.editArea.markdownView = preview
            if preview.superview == nil { try XCTUnwrap(vc.previewScrollView).addSubview(preview) }

            for presentation in [false, true] {
                vc.sessionPreviewMode = !presentation
                vc.sessionPresentationMode = presentation
                vc.editArea.isEditable = false

                window.makeFirstResponder(vc.notesTableView)
                vc.notesTableView.keyUp(with: try key(kVK_RightArrow, "\u{F703}", type: .keyUp))
                settle()
                XCTAssertFalse(window.firstResponder === vc.editArea, "Right Arrow, presentation \(presentation)")
                XCTAssertFalse(vc.editArea.isEditable)

                window.makeFirstResponder(vc.search)
                try command(#selector(NSResponder.insertNewline(_:)), in: vc.search)
                settle()
                XCTAssertFalse(window.firstResponder === vc.editArea, "Return in the search field, presentation \(presentation)")
                XCTAssertFalse(vc.editArea.isEditable)
            }

            vc.sessionPresentationMode = false
            window.makeFirstResponder(vc.search)
            try command(#selector(NSResponder.insertNewline(_:)), in: vc.search)
            settle()
            XCTAssertTrue(window.firstResponder === vc.editArea, "with the editor on screen Return still goes to it")
        }
    }

    /// The field acted on the key-up of Down, Left and Return, which an input
    /// method's candidate window also produces.
    @MainActor
    func testTheSearchFieldLeavesAnInputMethodItsKeys() throws {
        try withListedNotes { vc, window in
            window.makeFirstResponder(vc.search)
            let editor = try XCTUnwrap(vc.search.currentEditor() as? NSTextView)
            editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertTrue(editor.hasMarkedText())
            for (code, selector) in [
                (kVK_DownArrow, #selector(NSResponder.moveDown(_:))), (kVK_LeftArrow, #selector(NSResponder.moveLeft(_:))),
                (kVK_Return, #selector(NSResponder.insertNewline(_:))),
            ] {
                XCTAssertFalse(try command(selector, in: vc.search))
                vc.search.keyUp(with: try key(code, "", type: .keyUp))
                settle()
                XCTAssertTrue(vc.search.hasFocus(), "\(selector)")
            }
            XCTAssertTrue(editor.hasMarkedText())
            editor.unmarkText()
            // Return stops the search the unmarked text would start later.
            try command(#selector(NSResponder.insertNewline(_:)), in: vc.search)
        }
    }

    @MainActor
    func testTheSearchFieldsKeysStillLeaveIt() throws {
        try withListedNotes { vc, window in
            window.makeFirstResponder(vc.search)
            XCTAssertTrue(try command(#selector(NSResponder.moveDown(_:)), in: vc.search))
            settle()
            XCTAssertTrue(window.firstResponder === vc.notesTableView)
            XCTAssertEqual(vc.notesTableView.selectedRow, 1)

            window.makeFirstResponder(vc.search)
            let editor = try XCTUnwrap(vc.search.currentEditor() as? NSTextView)
            editor.string = "two"
            XCTAssertFalse(try command(#selector(NSResponder.moveLeft(_:)), in: vc.search), "Left moves the caret in a query")
            editor.string = ""
            XCTAssertTrue(try command(#selector(NSResponder.moveLeft(_:)), in: vc.search))
            settle()
            XCTAssertTrue(window.firstResponder === vc.storageOutlineView)
        }
    }

    /// Shift with Up or Down extends the list's selection; the window's key
    /// handling then selected the one row again.
    @MainActor
    func testShiftArrowKeepsTheListsExtendedSelection() throws {
        try withListedNotes { vc, window in
            window.makeFirstResponder(vc.notesTableView)
            let down = try key(kVK_DownArrow, "\u{F701}", [.shift, .function, .numericPad])
            XCTAssertTrue(vc.handleKeyDown(with: down))
            vc.notesTableView.keyDown(with: down)
            settle()
            XCTAssertEqual(vc.notesTableView.selectedRowIndexes, [0, 1])

            XCTAssertFalse(vc.handleKeyDown(with: try key(kVK_DownArrow, "\u{F701}", [.function, .numericPad])))
            settle()
            XCTAssertEqual(vc.notesTableView.selectedRowIndexes.count, 1, "without Shift one row is selected")
        }
    }

    /// In a preview, where the title is locked, Command-Period cleared the
    /// list's selection and closed the note. It is the Mac's cancel: with nothing to cancel it leaves both alone, and with
    /// a find bar open it closes the bar.
    @MainActor
    func testCommandPeriodCancelsButNeverClosesTheNote() throws {
        try withListedNotes { vc, window in
            let project = UserDefaultsManagement.lastProject
            defer { UserDefaultsManagement.lastProject = project }
            let editable = vc.titleLabel.isEditable
            defer { vc.titleLabel.isEditable = editable }
            vc.titleLabel.isEditable = false
            let period = try key(kVK_ANSI_Period, ".", .command)
            window.makeFirstResponder(vc.notesTableView)
            _ = vc.handleKeyDown(with: period)
            settle()
            XCTAssertEqual(vc.notesTableView.selectedRow, 0)
            XCTAssertEqual(vc.editArea.string, "text of one")
            XCTAssertTrue(window.firstResponder === vc.notesTableView)

            vc.editArea.showSearchBar()
            XCTAssertTrue(vc.editArea.isSearchBarVisible)
            XCTAssertFalse(vc.handleKeyDown(with: period))
            XCTAssertFalse(vc.editArea.isSearchBarVisible)
            XCTAssertEqual(vc.notesTableView.selectedRow, 0)
        }
    }

    /// A search stopped at 100 notes matched by their text and did not say
    /// so. They were taken in the library's order, before the newest go
    /// first, so the note written last could be the one left out.
    @MainActor
    func testASearchListsEveryMatchInTheText() throws {
        try withListedNotes { vc, _ in
            let library = vc.storage.noteList
            let filtered = vc.filteredNoteList
            defer {
                vc.storage.noteList = library
                vc.filteredNoteList = filtered
            }
            let project = Project(url: tempDir, label: "keys", isRoot: true)
            vc.storage.noteList = try (0..<130).map { number in
                let url = tempDir.appendingPathComponent("n\(number).md")
                try "a needle here".write(to: url, atomically: true, encoding: .utf8)
                let note = Note(url: url, with: project)
                note.modifiedLocalAt = Date(timeIntervalSince1970: TimeInterval(number))
                return note
            }
            let done = expectation(description: "searched")
            vc.updateTable(search: true, searchText: "needle", projects: [project]) { done.fulfill() }
            wait(for: [done], timeout: 10)
            XCTAssertEqual(vc.notesTableView.noteList.count, 130)
            XCTAssertEqual(vc.notesTableView.noteList.first?.url.lastPathComponent, "n129.md")
        }
    }

    /// VoiceOver said nothing when a toast came and went.
    @MainActor
    func testEveryToastIsSpoken() {
        let manager = ToastManager()
        var spoken: [String] = []
        manager.announce = { spoken.append($0) }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        manager.showToast(ToastFactory.makeToast(message: "Saved", style: .success), in: container)
        manager.showToast(ToastFactory.makeToast(message: "note.pdf", title: "Exported"), in: container)
        manager.showToast(ToastFactory.makeActionToast(message: "Moved to Trash", actionTitle: "Undo") {}, in: container)
        manager.showToast(ToastFactory.makeToast(message: "Working"), in: container, persistent: true)
        manager.dismissCurrentToast()
        XCTAssertEqual(spoken, ["Saved", "Exported, note.pdf", "Moved to Trash", "Working"])
    }

    /// The selected row is a sand fill close to the paper; Increase Contrast
    /// draws its edge.
    @MainActor
    func testIncreaseContrastDrawsTheSelectedRowsEdge() throws {
        let previous = ThemedTableRowView.increasesContrast
        defer { ThemedTableRowView.increasesContrast = previous }
        let row = NoteRowView(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
        row.appearance = NSAppearance(named: .aqua)
        row.isSelected = true
        func brightness(at x: Int) throws -> CGFloat {
            let rep = try XCTUnwrap(row.bitmapImageRepForCachingDisplay(in: row.bounds))
            row.cacheDisplay(in: row.bounds, to: rep)
            let scale = rep.pixelsWide / 200
            return try XCTUnwrap(rep.colorAt(x: x * scale, y: 30 * scale)?.usingColorSpace(.sRGB)).brightnessComponent
        }
        ThemedTableRowView.increasesContrast = { false }
        XCTAssertGreaterThan(try brightness(at: 8), 0.85)
        ThemedTableRowView.increasesContrast = { true }
        XCTAssertLessThan(try brightness(at: 8), 0.5)
        XCTAssertGreaterThan(try brightness(at: 100), 0.85, "the fill stays")
    }

    /// The panel closes as Escape goes down, so the editor gets the key up
    /// alone; it moved the focus to the note list.
    @MainActor
    func testEscapeThatBeganElsewhereLeavesTheEditorFocused() throws {
        try withListedNotes { vc, window in
            window.makeFirstResponder(vc.editArea)
            let number = window.windowNumber
            func escape(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(
                    NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: number, context: nil,
                        characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: UInt16(kVK_Escape)))
            }
            vc.editArea.keyUp(with: try escape(.keyUp))
            XCTAssertTrue(window.firstResponder === vc.editArea)
            vc.editArea.keyDown(with: try escape(.keyDown))
            vc.editArea.keyUp(with: try escape(.keyUp))
            XCTAssertTrue(window.firstResponder === vc.notesTableView, "pressed in the editor it still goes to the list")
        }
    }

    /// `---` anywhere made a note slides, and a new type size left it in the
    /// source.
    @MainActor
    func testANewTypeSizeKeepsThePreviewOfANoteWithATable() throws {
        try withListedNotes { vc, _ in
            let note = try XCTUnwrap(EditTextView.note)
            note.content = NSMutableAttributedString(string: "| a |\n| --- |\n| b |\n")
            defer { note.discardPendingSave() }
            vc.enablePreview()
            for _ in 0..<50 where vc.editArea.markdownView?.pageStyleIsCurrent != true || vc.editArea.markdownView?.hasLoadedTemplate != true { settle() }
            let sizes = (UserDefaultsManagement.fontSize, UserDefaultsManagement.previewFontSize)
            defer { (UserDefaultsManagement.fontSize, UserDefaultsManagement.previewFontSize) = sizes }
            vc.adjustFontSize(by: 1)
            for _ in 0..<8 {
                settle()
                XCTAssertTrue(vc.sessionPreviewMode)
            }
            XCTAssertEqual(vc.editArea.markdownView?.pageStyleIsCurrent, true)
        }
    }

    /// The marks of a list search went into the text and on into the note, and
    /// stayed after the search was cleared.
    @MainActor
    func testSearchMarksAreDrawnAndNeverWritten() throws {
        try withListedNotes { vc, _ in
            let editor = try XCTUnwrap(vc.editArea)
            let note = try XCTUnwrap(EditTextView.note)
            let layout = try XCTUnwrap(editor.layoutManager)
            vc.search.stringValue = "text"
            editor.fill(note: note, options: FillOptions(highlight: true, saveTyping: false, force: false, needScrollToCursor: false))
            settle()
            let marked = layout.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil)
            XCTAssertNotNil(marked)
            XCTAssertNil(editor.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil))
            editor.saveTextStorageContent(to: note)
            XCTAssertNil(note.content.attribute(.backgroundColor, at: 0, effectiveRange: nil))
            // The find bar takes the marks away whole, not their background alone.
            editor.showSearchBar()
            editor.hideSearchBar()
            let left = layout.temporaryAttributes(atCharacterIndex: 0, effectiveRange: nil)
            XCTAssertNil(left[.backgroundColor])
            XCTAssertNil(left[.foregroundColor])
        }
    }

    /// File > Export and File > Move opened over the note list and out of
    /// place without it; they are submenus of the File menu.
    @MainActor
    func testTheFileMenuHoldsWhatTheListsMenuExportsAndMoves() throws {
        try withListedNotes { vc, _ in
            let file = try XCTUnwrap(NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.identifier?.rawValue == "fileMenu" })
            @MainActor func submenu(_ name: String) throws -> NSMenu {
                let menu = try XCTUnwrap(file.items.first { $0.identifier?.rawValue == name }?.submenu)
                menu.delegate?.menuNeedsUpdate?(menu)
                return menu
            }
            let export = try submenu("fileMenu.export")
            let source = try XCTUnwrap(vc.noteMenu.items.first { $0.identifier?.rawValue == "noteMenu.export" }?.submenu)
            XCTAssertEqual(export.items.map(\.title), source.items.map(\.title))
            XCTAssertEqual(export.items.compactMap(\.action), source.items.compactMap(\.action))
            XCTAssertFalse(export.items.isEmpty)
            let move = try submenu("fileMenu.move")
            XCTAssertTrue(move.items.contains { $0.action == #selector(ViewController.deleteNote(_:)) })
            vc.notesTableView.deselectAll(nil)
            let empty = try submenu("fileMenu.export")
            XCTAssertTrue(empty.items.isEmpty)
        }
    }

    @MainActor
    func testPreviewSearchBarCommandDeleteOnlyActsOnFocusedFieldAndSkipsIME() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 140), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }

        let otherField = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        let searchBar = PreviewSearchBar(frame: NSRect(x: 0, y: 40, width: 380, height: 40))
        window.contentView?.addSubview(otherField)
        window.contentView?.addSubview(searchBar)
        searchBar.setSearchText("needle", selectAll: false)

        let cmdDelete = try key(kVK_Delete, "\u{08}", .command)

        window.makeFirstResponder(otherField)
        XCTAssertFalse(searchBar.performKeyEquivalent(with: cmdDelete))
        XCTAssertEqual(searchBar.searchText, "needle")

        searchBar.focusSearchField(selectAll: false)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(searchBar.performKeyEquivalent(with: cmdDelete))
        editor.unmarkText()

        XCTAssertTrue(searchBar.performKeyEquivalent(with: cmdDelete))
        XCTAssertEqual(searchBar.searchText, "")
    }

    @MainActor
    func testSidebarRowDrawsIncreaseContrastBorderWhenEnabled() throws {
        let previous = ThemedTableRowView.increasesContrast
        defer { ThemedTableRowView.increasesContrast = previous }
        let row = SidebarTableRowView(frame: NSRect(x: 0, y: 0, width: 200, height: 34))
        row.appearance = NSAppearance(named: .aqua)
        row.isSelected = true
        func brightness(at x: Int) throws -> CGFloat {
            let rep = try XCTUnwrap(row.bitmapImageRepForCachingDisplay(in: row.bounds))
            row.cacheDisplay(in: row.bounds, to: rep)
            let scale = rep.pixelsWide / 200
            return try XCTUnwrap(rep.colorAt(x: x * scale, y: 17 * scale)?.usingColorSpace(.sRGB)).brightnessComponent
        }
        ThemedTableRowView.increasesContrast = { false }
        XCTAssertGreaterThan(try brightness(at: 6), 0.8)
        ThemedTableRowView.increasesContrast = { true }
        XCTAssertLessThan(try brightness(at: 6), 0.5)
    }

    @MainActor
    func testMainWindowPerformCloseDismissesSearchBarBeforeClosingWindow() throws {
        try withListedNotes { vc, window in
            let mainWindow = try XCTUnwrap(window as? MainWindow)
            vc.editArea.showSearchBar()
            XCTAssertTrue(vc.editArea.isSearchBarVisible)
            let closeItem = NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            mainWindow.performClose(closeItem)
            XCTAssertFalse(vc.editArea.isSearchBarVisible)
        }
    }

    /// The title is editable whenever a note is open, and Command-Period in
    /// the text took that for a rename and moved the focus to the list.
    @MainActor
    func testCommandPeriodLeavesTheTextAloneAndCancelsARename() throws {
        try withListedNotes { vc, window in
            let wasEditable = vc.titleLabel.isEditable
            defer { vc.titleLabel.isEditable = wasEditable }
            vc.titleLabel.isEditable = true
            vc.editArea.isEditable = true
            let period = try key(kVK_ANSI_Period, ".", .command)

            window.makeFirstResponder(vc.editArea)
            XCTAssertTrue(vc.handleKeyDown(with: period), "the text handles it")
            XCTAssertTrue(window.firstResponder === vc.editArea)

            window.makeFirstResponder(vc.titleLabel)
            XCTAssertTrue(vc.titleLabel.hasFocus())
            XCTAssertFalse(vc.handleKeyDown(with: period))
            XCTAssertTrue(window.firstResponder === vc.notesTableView)
        }
    }

    /// The presenter's hint to press Esc took the place of the progress of an
    /// export that opened the slides only to print them.
    @MainActor
    func testExportingADeckDoesNotShowThePresentersHint() throws {
        try withListedNotes { vc, _ in
            let note = try XCTUnwrap(EditTextView.note)
            note.content = NSMutableAttributedString(string: "# One\n\n---\n\n# Two\n")
            let state = (vc.sessionFullScreenMode, vc.sessionIsExportingPPT, ExportHosts.current)
            let columns = (vc.isSidebarVisible, vc.isNotelistVisible)
            defer {
                (vc.sessionFullScreenMode, vc.sessionIsExportingPPT, ExportHosts.current) = state
                vc.resumeColumnAutosave()
                if columns.0 { vc.showSidebar("") } else { vc.hideSidebar("") }
                if columns.1 { vc.showNoteList("") } else { vc.hideNoteList("") }
            }
            // Nothing is printed, and the window is not moved to full screen.
            ExportHosts.current = { nil }
            vc.sessionFullScreenMode = true
            vc.sessionIsExportingPPT = false
            vc.exportMiaoYanPPT(vc)
            XCTAssertTrue(vc.sessionMagicPPTMode)
            // Its page takes the main thread first; the hint came after 0.6s.
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            @MainActor func words(_ view: NSView) -> [String] { view.subviews.flatMap { [($0 as? NSTextField)?.stringValue ?? ""] + words($0) } }
            XCTAssertFalse(words(vc.view).contains(I18n.str("Press Esc to exit")))

            vc.sessionFullScreenMode = false
            vc.finishPPTExport()
            settle()
            XCTAssertFalse(vc.sessionMagicPPTMode)
        }
    }

    /// Ticked in the preview, then another note opened for editing: the page
    /// goes first, and the editor's older text was saved over the tick.
    @MainActor
    func testATickSurvivesOpeningAnotherNoteForEditing() throws {
        try withListedNotes { vc, _ in
            let note = try XCTUnwrap(EditTextView.note)
            note.content = NSMutableAttributedString(string: "- [ ] task")
            vc.editArea.publishStorage(note.content, owner: note)
            defer { note.discardPendingSave() }
            let shown = vc.editArea.markdownView
            let preview = UpdateCountingPreviewView(frame: .zero, note: note, closure: {})
            defer {
                preview.removeFromSuperview()
                vc.editArea.markdownView = shown
            }
            vc.editArea.markdownView = preview
            try XCTUnwrap(vc.previewScrollView).addSubview(preview)
            vc.sessionPreviewMode = true
            vc.editArea.isEditable = false
            HandlerCheckbox().userContentController(WKUserContentController(), didReceive: PreviewTick(line: 1, page: preview))
            XCTAssertEqual(note.content.string, "- [x] task")
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            XCTAssertEqual(preview.updates, 0, "the page drew the tick itself")

            vc.exitPreviewSynchronouslyForNavigation()
            vc.notesTableView.selectRowIndexes([1], byExtendingSelection: false)
            settle()
            XCTAssertEqual(note.content.string, "- [x] task")
        }
    }

    /// The tick's undo was kept by the window's list, so Command-Z in the
    /// list wrote the old mark into the note opened since, at the same place.
    @MainActor
    func testUndoAfterATickNeverEditsTheNoteOpenedSince() throws {
        try withListedNotes { vc, window in
            let note = try XCTUnwrap(EditTextView.note)
            let next = vc.notesTableView.noteList[1]
            let list = try XCTUnwrap((window.windowController as? MainWindowController)?.notesListUndoManager)
            list.removeAllActions()
            defer { list.removeAllActions() }
            note.content = NSMutableAttributedString(string: "- [ ] task")
            vc.editArea.publishStorage(note.content, owner: note)
            defer { note.discardPendingSave() }
            let shown = vc.editArea.markdownView
            let preview = MPreviewView(frame: .zero, note: note, closure: {})
            defer {
                preview.removeFromSuperview()
                vc.editArea.markdownView = shown
            }
            vc.editArea.markdownView = preview
            try XCTUnwrap(vc.previewScrollView).addSubview(preview)
            vc.sessionPreviewMode = true
            vc.editArea.isEditable = false
            // Behind the preview the editor is no wider than nothing, which is
            // what sent its undo to the list.
            let panes = try XCTUnwrap(vc.editorContentSplitView)
            vc.previewScrollView?.isHidden = false
            panes.setDisplayMode(.previewOnly, animated: false)
            defer { panes.setDisplayMode(.editorOnly, animated: false) }
            window.layoutIfNeeded()
            XCTAssertLessThanOrEqual(vc.editArea.visibleRect.width, 1)
            window.makeFirstResponder(vc.notesTableView)
            HandlerCheckbox().userContentController(WKUserContentController(), didReceive: PreviewTick(line: 1, page: preview))
            settle()
            XCTAssertEqual(note.content.string, "- [x] task")
            XCTAssertFalse(list.canUndo, "the list has nothing of the tick")
            XCTAssertTrue(vc.editArea.undoManager === list, "text behind a page is not undone")

            vc.exitPreviewSynchronouslyForNavigation()
            vc.notesTableView.selectRowIndexes([1], byExtendingSelection: false)
            settle()
            XCTAssertTrue(vc.editArea.storageNote === next)
            XCTAssertTrue(vc.editArea.isEditable)
            window.makeFirstResponder(vc.notesTableView)
            for manager in [vc.notesTableView.undoManager, window.undoManager] where manager?.canUndo == true { manager?.undo() }
            XCTAssertEqual(vc.editArea.string, "text of two")
            XCTAssertEqual(next.content.string, "text of two")

            // Typing keeps its undo, and the tick has its own back in its note.
            window.makeFirstResponder(vc.editArea)
            vc.editArea.insertText("typed ", replacementRange: NSRange(location: 0, length: 0))
            settle()
            vc.editArea.breakUndoCoalescing()
            XCTAssertEqual(next.content.string, "typed text of two")
            XCTAssertTrue(window.undoManager === vc.editArea.undoManager)
            window.undoManager?.undo()
            XCTAssertEqual(next.content.string, "text of two")
            next.discardPendingSave()

            vc.notesTableView.selectRowIndexes([0], byExtendingSelection: false)
            settle()
            window.makeFirstResponder(vc.editArea)
            XCTAssertEqual(vc.editArea.string, "- [x] task")
            window.undoManager?.undo()
            XCTAssertEqual(note.content.string, "- [ ] task")

            // The title's own editing goes where it went.
            vc.titleLabel.isEditable = true
            window.makeFirstResponder(vc.titleLabel)
            XCTAssertTrue(window.undoManager === list)
        }
    }
}

@MainActor
private final class UpdateCountingPreviewView: MPreviewView {
    private(set) var updates = 0

    override func updateContent(note: Note, preserveScroll: Bool = true) {
        updates += 1
        super.updateContent(note: note, preserveScroll: preserveScroll)
    }
}
